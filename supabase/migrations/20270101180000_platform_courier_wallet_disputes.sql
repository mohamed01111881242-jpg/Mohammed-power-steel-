-- Platform/free courier wallet dispute workflow.
-- This ledger has its own status and entry-type contract; do not reuse the
-- delivery-company reversal row model.
begin;

create table if not exists public.platform_courier_wallet_disputes (
 id uuid primary key default gen_random_uuid(),
 courier_user_id uuid not null references auth.users(id) on delete restrict,
 ledger_entry_id uuid not null references public.platform_courier_wallet_ledger(id) on delete restrict,
 opened_by uuid not null references auth.users(id) on delete restrict,
 reason text not null check(length(trim(reason)) between 10 and 1000),
 previous_entry_status text not null check(previous_entry_status in ('pending','approved','paid')),
 status text not null default 'open'
  check(status in ('open','resolved_upheld','resolved_reversed')),
 resolution_note text not null default '',
 reviewed_by uuid references auth.users(id),
 reviewed_at timestamptz,
 created_at timestamptz not null default now(),
 unique(ledger_entry_id)
);
create index if not exists platform_courier_wallet_disputes_courier_idx
 on public.platform_courier_wallet_disputes(courier_user_id,created_at desc);
create index if not exists platform_courier_wallet_disputes_status_idx
 on public.platform_courier_wallet_disputes(status,created_at desc);
alter table public.platform_courier_wallet_disputes enable row level security;
revoke all on public.platform_courier_wallet_disputes from public,anon,authenticated;
grant select on public.platform_courier_wallet_disputes to authenticated;
drop policy if exists platform_courier_wallet_disputes_select_own on public.platform_courier_wallet_disputes;
create policy platform_courier_wallet_disputes_select_own
 on public.platform_courier_wallet_disputes
 for select to authenticated
 using ((select auth.uid())=courier_user_id);

-- A disputed credit is excluded from spendable balance while the dispute is
-- open. A disputed deduction remains charged until upheld or reversed; this is
-- deliberately conservative and cannot increase the courier's spendable funds.
create or replace function public.get_my_platform_courier_wallet_summary()
returns jsonb
language plpgsql
stable
set search_path=''
as $$
declare
 v_user uuid:=auth.uid();
 v_credit numeric(12,2);
 v_debit numeric(12,2);
 v_pending numeric(12,2);
 v_reserved numeric(12,2);
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;

 select
  coalesce(sum(l.amount_egp) filter(
   where l.entry_type in ('earning','bonus','adjustment')
    and l.status in ('approved','paid')
    and not exists(
     select 1 from public.platform_courier_wallet_disputes d
     where d.ledger_entry_id=l.id and d.status='open'
    )
  ),0),
  coalesce(sum(l.amount_egp) filter(
   where l.entry_type='deduction' and l.status in ('approved','paid')
  ),0),
  coalesce(sum(l.amount_egp) filter(where l.status='pending'),0)
 into v_credit,v_debit,v_pending
 from public.platform_courier_wallet_ledger l
 where l.courier_user_id=v_user and l.status in ('pending','approved','paid');

 select coalesce(sum(p.amount_egp),0) into v_reserved
 from public.platform_courier_payout_requests p
 where p.courier_user_id=v_user and p.status in ('pending','approved','paid');

 return jsonb_build_object(
  'posted_credit',v_credit,'posted_debit',v_debit,'pending_entries',v_pending,
  'reserved_payouts',v_reserved,
  'available_balance',greatest(0,v_credit-v_debit-v_reserved)
 );
end;
$$;
revoke all on function public.get_my_platform_courier_wallet_summary() from public,anon;
grant execute on function public.get_my_platform_courier_wallet_summary() to authenticated;

-- The database trigger is the final guard for every payout request, regardless
-- of whether it was submitted through the courier app or another trusted path.
create or replace function private.guard_platform_courier_payout_balance()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare
 v_credit numeric(12,2);
 v_debit numeric(12,2);
 v_reserved numeric(12,2);
begin
 perform pg_advisory_xact_lock(hashtextextended(new.courier_user_id::text,0));

 select
  coalesce(sum(l.amount_egp) filter(
   where l.entry_type in ('earning','bonus','adjustment')
    and not exists(
     select 1 from public.platform_courier_wallet_disputes d
     where d.ledger_entry_id=l.id and d.status='open'
    )
  ),0),
  coalesce(sum(l.amount_egp) filter(where l.entry_type='deduction'),0)
 into v_credit,v_debit
 from public.platform_courier_wallet_ledger l
 where l.courier_user_id=new.courier_user_id and l.status in ('approved','paid');

 select coalesce(sum(p.amount_egp),0) into v_reserved
 from public.platform_courier_payout_requests p
 where p.courier_user_id=new.courier_user_id
  and p.status in ('pending','approved','paid');

 if new.amount_egp>greatest(0,v_credit-v_debit-v_reserved) then
  raise exception 'الرصيد المتاح لا يكفي بعد استبعاد الحركات محل الاعتراض وطلبات السحب الأخرى'
   using errcode='23514';
 end if;
 return new;
end;
$$;
drop trigger if exists platform_courier_payout_balance_guard on public.platform_courier_payout_requests;
create trigger platform_courier_payout_balance_guard
before insert on public.platform_courier_payout_requests
for each row execute function private.guard_platform_courier_payout_balance();

-- Drop/recreate because the return contract now includes dispute metadata.
drop function if exists public.list_my_platform_courier_wallet_entries();
create function public.list_my_platform_courier_wallet_entries()
returns table(
 id uuid,entry_type text,amount_egp numeric,status text,description text,
 created_at timestamptz,dispute_id uuid,dispute_status text,dispute_reason text
)
language sql
stable
set search_path=''
as $$
 select l.id,l.entry_type,l.amount_egp,l.status,l.description,l.created_at,
  d.id,d.status,d.reason
 from public.platform_courier_wallet_ledger l
 left join public.platform_courier_wallet_disputes d on d.ledger_entry_id=l.id
 where l.courier_user_id=(select auth.uid())
 order by l.created_at desc limit 50;
$$;
revoke all on function public.list_my_platform_courier_wallet_entries() from public,anon;
grant execute on function public.list_my_platform_courier_wallet_entries() to authenticated;

create or replace function public.create_my_platform_courier_wallet_dispute(
 p_ledger_entry_id uuid,p_reason text
)
returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
 v_user uuid:=auth.uid();
 v_entry public.platform_courier_wallet_ledger%rowtype;
 v_dispute uuid;
 v_reason text:=trim(coalesce(p_reason,''));
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if length(v_reason) not between 10 and 1000 then
  raise exception 'اكتب سبب الاعتراض بوضوح (من 10 إلى 1000 حرف)' using errcode='22023';
 end if;

 if not exists(select 1 from public.platform_courier_profiles p
  where p.user_id=v_user and p.approval_status='approved') then
  raise exception 'حساب مندوب معارف الحر غير معتمد' using errcode='42501';
 end if;

 -- Match the ledger trigger's lock order: row lock first, then account advisory lock.
 select * into v_entry
 from public.platform_courier_wallet_ledger l
 where l.id=p_ledger_entry_id and l.courier_user_id=v_user
 for update;
 if not found then raise exception 'الحركة المالية غير موجودة أو لا تخص حسابك' using errcode='42501'; end if;
 perform pg_advisory_xact_lock(hashtextextended(v_user::text,0));
 if v_entry.status not in ('pending','approved','paid') then
  raise exception 'لا يمكن الاعتراض على هذه الحركة في حالتها الحالية' using errcode='55000';
 end if;

 insert into public.platform_courier_wallet_disputes(
  courier_user_id,ledger_entry_id,opened_by,reason,previous_entry_status
 ) values(v_user,p_ledger_entry_id,v_user,v_reason,v_entry.status)
 returning id into v_dispute;
 return v_dispute;
exception
 when unique_violation then
  raise exception 'سبق تسجيل اعتراض على هذه الحركة المالية' using errcode='23505';
end;
$$;

create or replace function public.list_my_platform_courier_wallet_disputes()
returns table(
 dispute_id uuid,ledger_entry_id uuid,entry_type text,amount_egp numeric,
 reason text,status text,resolution_note text,created_at timestamptz,reviewed_at timestamptz
)
language sql
stable
set search_path=''
as $$
 select d.id,d.ledger_entry_id,l.entry_type,l.amount_egp,d.reason,d.status,
  d.resolution_note,d.created_at,d.reviewed_at
 from public.platform_courier_wallet_disputes d
 join public.platform_courier_wallet_ledger l on l.id=d.ledger_entry_id
 where d.courier_user_id=(select auth.uid())
 order by d.created_at desc limit 50;
$$;
revoke all on function public.list_my_platform_courier_wallet_disputes() from public,anon;
grant execute on function public.list_my_platform_courier_wallet_disputes() to authenticated;

create or replace function public.admin_list_platform_courier_wallet_disputes()
returns table(
 dispute_id uuid,courier_user_id uuid,display_name text,phone text,
 ledger_entry_id uuid,entry_type text,amount_egp numeric,reason text,
 status text,created_at timestamptz,resolution_note text
)
language plpgsql
stable
security definer
set search_path=''
as $$
begin
 if not public.admin_check_platform_permission('finance.read') then
  raise exception 'Platform admin access required' using errcode='42501';
 end if;
 return query
 select d.id,d.courier_user_id,c.display_name,c.phone,d.ledger_entry_id,
  l.entry_type,l.amount_egp,d.reason,d.status,d.created_at,d.resolution_note
 from public.platform_courier_wallet_disputes d
 join public.platform_courier_profiles c on c.user_id=d.courier_user_id
 join public.platform_courier_wallet_ledger l on l.id=d.ledger_entry_id
 order by (d.status='open') desc,d.created_at desc limit 200;
end;
$$;

create or replace function public.admin_review_platform_courier_wallet_dispute(
 p_dispute_id uuid,p_decision text,p_note text default ''
)
returns boolean
language plpgsql
security definer
set search_path=''
as $$
declare
 v_dispute public.platform_courier_wallet_disputes%rowtype;
 v_entry public.platform_courier_wallet_ledger%rowtype;
 v_note text:=left(trim(coalesce(p_note,'')),1000);
begin
 if not public.admin_check_platform_permission('finance.manage') then
  raise exception 'Platform admin access required' using errcode='42501';
 end if;
 if p_decision is null or p_decision not in ('uphold','reverse') then
  raise exception 'قرار الاعتراض غير صالح' using errcode='22023';
 end if;

 select * into v_dispute from public.platform_courier_wallet_disputes d
 where d.id=p_dispute_id for update;
 if not found then raise exception 'الاعتراض غير موجود' using errcode='P0002'; end if;
 if v_dispute.status<>'open' then
  if (p_decision='uphold' and v_dispute.status='resolved_upheld')
   or (p_decision='reverse' and v_dispute.status='resolved_reversed') then
   return true;
  end if;
  raise exception 'تمت معالجة هذا الاعتراض من قبل' using errcode='55000';
 end if;

 select * into v_entry from public.platform_courier_wallet_ledger l
 where l.id=v_dispute.ledger_entry_id and l.courier_user_id=v_dispute.courier_user_id
 for update;
 if not found then
  raise exception 'الحركة المالية غير موجودة؛ يلزم فحص الاعتراض' using errcode='55000';
 end if;
 -- Keep the same row-then-advisory lock order as the platform ledger trigger.
 perform pg_advisory_xact_lock(hashtextextended(v_dispute.courier_user_id::text,0));
 if v_entry.status<>v_dispute.previous_entry_status then
  raise exception 'حالة الحركة المالية تغيرت؛ يلزم فحصها قبل اعتماد الاعتراض' using errcode='55000';
 end if;

 if p_decision='reverse' then
  -- The platform ledger has no reversal entry_type. Its supported, auditable
  -- reversal state is status='reversed'; amount and original row are retained.
  update public.platform_courier_wallet_ledger
  set status='reversed'
  where id=v_entry.id;
 end if;

 update public.platform_courier_wallet_disputes
 set status=case when p_decision='uphold' then 'resolved_upheld' else 'resolved_reversed' end,
  resolution_note=v_note,reviewed_by=auth.uid(),reviewed_at=now()
 where id=p_dispute_id;

 begin
  perform private.queue_maaref_notification(
   v_dispute.courier_user_id,
   'platform-courier-wallet-dispute:'||p_dispute_id::text||':'||p_decision,
   'finance',
   case when p_decision='uphold' then 'تمت مراجعة اعتراض المحفظة' else 'تم تصحيح الحركة المالية بعد الاعتراض' end,
   coalesce(nullif(v_note,''),case when p_decision='uphold' then 'تمت مراجعة الحركة والإبقاء عليها.' else 'تم عكس الحركة محل الاعتراض.' end),
   'courier.html#freeCourierWallet',
   jsonb_build_object('dispute_id',p_dispute_id,'decision',p_decision)
  );
 exception when others then
  raise warning 'Platform courier wallet dispute saved but notification failed: %',sqlerrm;
 end;
 return true;
end;
$$;

create or replace function public.admin_review_platform_courier_payout(
 p_payout_id uuid,p_decision text,p_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
 v_user uuid;
 v_amount numeric(12,2);
 v_status text;
 v_credit numeric(12,2);
 v_debit numeric(12,2);
 v_reserved numeric(12,2);
begin
 if not public.admin_check_platform_permission('finance.manage') then
  raise exception 'Platform admin access required' using errcode='42501';
 end if;
 if p_decision is null or p_decision not in ('approved','rejected','paid') then
  raise exception 'Invalid decision' using errcode='22023';
 end if;
 select p.courier_user_id,p.amount_egp,p.status
 into v_user,v_amount,v_status
 from public.platform_courier_payout_requests p
 where p.id=p_payout_id
 for update;
 if v_user is null then raise exception 'طلب السحب غير موجود' using errcode='P0002'; end if;
 if p_decision='paid' and v_status='paid' then
  return jsonb_build_object('status','paid','amount_egp',v_amount,'idempotent_replay',true);
 end if;
 if (p_decision in ('approved','rejected') and v_status<>'pending')
  or (p_decision='paid' and v_status<>'approved') then
  raise exception 'حالة طلب السحب لا تسمح بهذا القرار' using errcode='55000';
 end if;

 if p_decision in ('approved','paid') then
  -- Serialize the decision with platform wallet postings and open disputes.
  perform pg_advisory_xact_lock(hashtextextended(v_user::text,0));
  select
   coalesce(sum(l.amount_egp) filter(
    where l.entry_type in ('earning','bonus','adjustment')
     and not exists(
      select 1 from public.platform_courier_wallet_disputes d
      where d.ledger_entry_id=l.id and d.status='open'
     )
   ),0),
   coalesce(sum(l.amount_egp) filter(where l.entry_type='deduction'),0)
  into v_credit,v_debit
  from public.platform_courier_wallet_ledger l
  where l.courier_user_id=v_user and l.status in ('approved','paid');
  select coalesce(sum(p.amount_egp),0) into v_reserved
  from public.platform_courier_payout_requests p
  where p.courier_user_id=v_user and p.status in ('pending','approved','paid');
  if v_credit-v_debit-v_reserved<0 then
   raise exception 'لا يمكن اعتماد أو صرف السحب؛ الرصيد المتاح غير كافٍ بعد الاعتراضات والحجوزات الحالية'
    using errcode='23514';
  end if;
 end if;

 update public.platform_courier_payout_requests
 set status=p_decision,reviewed_by=auth.uid(),reviewed_at=now(),
  review_note=left(coalesce(p_note,''),300),
  paid_at=case when p_decision='paid' then now() else paid_at end
 where id=p_payout_id;

 perform private.queue_maaref_notification(
  v_user,'platform-courier-payout-status:'||p_payout_id::text||':'||p_decision,
  'finance',
  case p_decision when 'approved' then 'تمت الموافقة على طلب السحب'
   when 'rejected' then 'تم رفض طلب السحب' else 'تم تسجيل صرف مستحقاتك' end,
  case p_decision when 'approved' then 'تم اعتماد طلب السحب، وسيتم تحديث حالته بعد الصرف.'
   when 'rejected' then 'راجع إدارة معارف لمعرفة سبب الرفض.'
   else 'تم تسجيل صرف مبلغ السحب في حسابك.' end,
  'courier.html',jsonb_build_object('payout_request_id',p_payout_id,'amount_egp',v_amount)
 );
 return jsonb_build_object('status',p_decision,'amount_egp',v_amount,'idempotent_replay',false);
end;
$function$;

revoke all on function public.admin_review_platform_courier_payout(uuid,text,text) from public,anon;
grant execute on function public.admin_review_platform_courier_payout(uuid,text,text) to authenticated;
revoke all on function public.create_my_platform_courier_wallet_dispute(uuid,text) from public,anon;
revoke all on function public.list_my_platform_courier_wallet_disputes() from public,anon;
revoke all on function public.admin_list_platform_courier_wallet_disputes() from public,anon;
revoke all on function public.admin_review_platform_courier_wallet_dispute(uuid,text,text) from public,anon;
grant execute on function public.create_my_platform_courier_wallet_dispute(uuid,text) to authenticated;
grant execute on function public.list_my_platform_courier_wallet_disputes() to authenticated;
grant execute on function public.admin_list_platform_courier_wallet_disputes() to authenticated;
grant execute on function public.admin_review_platform_courier_wallet_dispute(uuid,text,text) to authenticated;

commit;
