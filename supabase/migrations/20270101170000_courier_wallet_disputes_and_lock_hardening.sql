-- Courier wallet dispute lifecycle and symmetric account locking for ledger moves.
begin;

-- Ledger UPDATE/DELETE operations must serialize against payout reservations for
-- both the old and new account. Locking only NEW would let a transfer out of an
-- account race a payout request against the old account's balance.
create or replace function private.lock_company_courier_wallet_ledger()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare
 v_old_org uuid;
 v_old_user uuid;
 v_new_org uuid;
 v_new_user uuid;
begin
 if tg_op in ('UPDATE','DELETE') then
  v_old_org:=old.organization_id;
  v_old_user:=old.courier_user_id;
 end if;
 if tg_op in ('INSERT','UPDATE') then
  v_new_org:=new.organization_id;
  v_new_user:=new.courier_user_id;
 end if;

 perform 1
 from public.memberships m
 where (m.organization_id,m.user_id) in (
  (v_old_org,v_old_user),(v_new_org,v_new_user)
 )
 order by m.organization_id,m.user_id
 for update;

 if tg_op='DELETE' then return old; end if;
 return new;
end;
$$;

drop trigger if exists company_courier_wallet_ledger_lock on public.courier_wallet_ledger;
create trigger company_courier_wallet_ledger_lock
before insert or update or delete on public.courier_wallet_ledger
for each row execute function private.lock_company_courier_wallet_ledger();

-- Platform wallet updates may move a ledger row between courier accounts.
-- Acquire both advisory locks in deterministic order to avoid a balance race
-- and to avoid lock-order deadlocks when two rows are moved in opposite ways.
create or replace function private.lock_platform_courier_wallet_ledger()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare
 v_old_user uuid;
 v_new_user uuid;
 v_lock_user uuid;
begin
 if tg_op in ('UPDATE','DELETE') then v_old_user:=old.courier_user_id; end if;
 if tg_op in ('INSERT','UPDATE') then v_new_user:=new.courier_user_id; end if;

 for v_lock_user in
  select distinct x.user_id
  from unnest(array[v_old_user,v_new_user]) as x(user_id)
  where x.user_id is not null
  order by x.user_id
 loop
  perform pg_advisory_xact_lock(hashtextextended(v_lock_user::text,0));
 end loop;

 if tg_op='DELETE' then return old; end if;
 return new;
end;
$$;

drop trigger if exists platform_courier_wallet_ledger_lock on public.platform_courier_wallet_ledger;
create trigger platform_courier_wallet_ledger_lock
before insert or update or delete on public.platform_courier_wallet_ledger
for each row execute function private.lock_platform_courier_wallet_ledger();

create table if not exists public.courier_wallet_disputes (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete restrict,
 courier_user_id uuid not null references auth.users(id) on delete restrict,
 ledger_entry_id uuid not null references public.courier_wallet_ledger(id) on delete restrict,
 opened_by uuid not null references auth.users(id) on delete restrict,
 reason text not null check(length(trim(reason)) between 10 and 1000),
 previous_entry_status text not null check(previous_entry_status in ('pending_review','posted')),
 status text not null default 'open'
  check(status in ('open','resolved_upheld','resolved_reversed')),
 resolution_note text not null default '',
 reviewed_by uuid references auth.users(id),
 reviewed_at timestamptz,
 created_at timestamptz not null default now(),
 unique(ledger_entry_id)
);
create index if not exists courier_wallet_disputes_company_idx
 on public.courier_wallet_disputes(organization_id,status,created_at desc);
create index if not exists courier_wallet_disputes_courier_idx
 on public.courier_wallet_disputes(courier_user_id,created_at desc);
alter table public.courier_wallet_disputes enable row level security;
revoke all on public.courier_wallet_disputes from public,anon,authenticated;

create or replace function public.list_my_courier_wallet_entries(p_organization_id uuid)
returns table(
 id uuid,entry_type text,amount_egp numeric,status text,description text,
 created_at timestamptz,dispute_id uuid,dispute_status text,dispute_reason text
)
language plpgsql
stable
security definer
set search_path=''
as $$
begin
 if auth.uid() is null or not private.is_org_member(p_organization_id)
  or not exists(select 1 from public.organizations o where o.id=p_organization_id and o.account_type='delivery_company') then
  raise exception 'عضوية شركة التوصيل مطلوبة' using errcode='42501';
 end if;

 return query
 select l.id,l.entry_type,l.amount_egp,l.status,l.description,l.created_at,
  d.id,d.status,d.reason
 from public.courier_wallet_ledger l
 left join public.courier_wallet_disputes d on d.ledger_entry_id=l.id
 where l.organization_id=p_organization_id and l.courier_user_id=auth.uid()
 order by l.created_at desc
 limit 100;
end;
$$;

create or replace function public.create_my_courier_wallet_dispute(
 p_organization_id uuid,p_ledger_entry_id uuid,p_reason text
)
returns uuid
language plpgsql
security definer
set search_path=''
as $$
declare
 v_entry public.courier_wallet_ledger%rowtype;
 v_dispute uuid;
 v_reason text:=trim(coalesce(p_reason,''));
begin
 if auth.uid() is null or not private.is_org_member(p_organization_id)
  or not exists(select 1 from public.organizations o where o.id=p_organization_id and o.account_type='delivery_company') then
  raise exception 'عضوية شركة التوصيل مطلوبة' using errcode='42501';
 end if;
 if length(v_reason) not between 10 and 1000 then
  raise exception 'اكتب سبب الاعتراض بوضوح (من 10 إلى 1000 حرف)' using errcode='22023';
 end if;

 select * into v_entry
 from public.courier_wallet_ledger l
 where l.id=p_ledger_entry_id
  and l.organization_id=p_organization_id
  and l.courier_user_id=auth.uid()
 for update;

 if not found then
  raise exception 'الحركة المالية غير موجودة أو لا تخص حسابك' using errcode='42501';
 end if;
 if v_entry.status not in ('pending_review','posted') or v_entry.entry_type='reversal' then
  raise exception 'لا يمكن الاعتراض على هذه الحركة في حالتها الحالية' using errcode='55000';
 end if;

 insert into public.courier_wallet_disputes(
  organization_id,courier_user_id,ledger_entry_id,opened_by,reason,previous_entry_status
 ) values(
  p_organization_id,auth.uid(),p_ledger_entry_id,auth.uid(),v_reason,v_entry.status
 ) returning id into v_dispute;

 -- Freeze a positive posted credit, but keep posted deductions charged.
 -- Pending entries remain pending; the dispute record carries their review state.
 if v_entry.status='posted' and v_entry.amount_egp>0 then
  update public.courier_wallet_ledger set status='disputed' where id=p_ledger_entry_id;
 end if;

 return v_dispute;
exception
 when unique_violation then
  raise exception 'سبق تسجيل اعتراض على هذه الحركة المالية' using errcode='23505';
end;
$$;

create or replace function public.list_my_courier_wallet_disputes()
returns table(
 dispute_id uuid,ledger_entry_id uuid,entry_type text,amount_egp numeric,
 reason text,status text,resolution_note text,created_at timestamptz,reviewed_at timestamptz
)
language plpgsql
stable
security definer
set search_path=''
as $$
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول' using errcode='42501'; end if;
 return query
 select d.id,d.ledger_entry_id,l.entry_type,l.amount_egp,d.reason,d.status,
  d.resolution_note,d.created_at,d.reviewed_at
 from public.courier_wallet_disputes d
 join public.courier_wallet_ledger l on l.id=d.ledger_entry_id
 where d.courier_user_id=auth.uid()
 order by d.created_at desc limit 100;
end;
$$;

create or replace function public.list_company_courier_wallet_disputes(p_organization_id uuid)
returns table(
 dispute_id uuid,courier_user_id uuid,ledger_entry_id uuid,entry_type text,
 amount_egp numeric,reason text,status text,created_at timestamptz,
 resolution_note text,reviewed_at timestamptz
)
language plpgsql
stable
security definer
set search_path=''
as $$
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'صلاحية إدارة شركة التوصيل مطلوبة' using errcode='42501';
 end if;
 return query
 select d.id,d.courier_user_id,d.ledger_entry_id,l.entry_type,l.amount_egp,
  d.reason,d.status,d.created_at,d.resolution_note,d.reviewed_at
 from public.courier_wallet_disputes d
 join public.courier_wallet_ledger l on l.id=d.ledger_entry_id
 where d.organization_id=p_organization_id
 order by (d.status='open') desc,d.created_at desc limit 200;
end;
$$;

create or replace function public.review_company_courier_wallet_dispute(
 p_dispute_id uuid,p_decision text,p_note text default ''
)
returns boolean
language plpgsql
security definer
set search_path=''
as $$
declare
 v_dispute public.courier_wallet_disputes%rowtype;
 v_entry public.courier_wallet_ledger%rowtype;
 v_note text:=left(trim(coalesce(p_note,'')),1000);
begin
 select * into v_dispute
 from public.courier_wallet_disputes d
 where d.id=p_dispute_id
 for update;
 if not found or not private.has_org_role(v_dispute.organization_id,array['owner','admin','manager']) then
  raise exception 'الاعتراض غير موجود أو لا تملك صلاحية مراجعته' using errcode='42501';
 end if;
 if p_decision is null or p_decision not in ('uphold','reverse') then
  raise exception 'قرار الاعتراض غير صالح' using errcode='22023';
 end if;
 if v_dispute.status<>'open' then
  if (p_decision='uphold' and v_dispute.status='resolved_upheld')
   or (p_decision='reverse' and v_dispute.status='resolved_reversed') then
   return true;
  end if;
  raise exception 'تمت معالجة هذا الاعتراض من قبل' using errcode='55000';
 end if;

 select * into v_entry
 from public.courier_wallet_ledger l
 where l.id=v_dispute.ledger_entry_id
 for update;
 if not found or not (
  (v_dispute.previous_entry_status='posted' and (
    (v_entry.amount_egp>0 and v_entry.status='disputed')
    or (v_entry.amount_egp<0 and v_entry.status='posted')
  ))
  or (v_dispute.previous_entry_status='pending_review' and v_entry.status='pending_review')
 ) then
  raise exception 'حالة الحركة المالية لا تطابق سجل الاعتراض' using errcode='55000';
 end if;

 if p_decision='uphold' then
  update public.courier_wallet_ledger
  set status=v_dispute.previous_entry_status,
   reviewed_by=auth.uid(),reviewed_at=now()
  where id=v_entry.id;
  update public.courier_wallet_disputes
  set status='resolved_upheld',resolution_note=v_note,
   reviewed_by=auth.uid(),reviewed_at=now()
  where id=p_dispute_id;
 else
  -- A pending_review entry has never affected the posted balance, so reversing
  -- it must not create a posted debit. Only posted entries need an offsetting row.
  if v_dispute.previous_entry_status='posted' then
   if exists(select 1 from public.courier_wallet_ledger l where l.reversal_of=v_entry.id) then
    raise exception 'توجد حركة عكس مسجلة بالفعل لهذه الحركة؛ يلزم فحصها يدويًا' using errcode='23505';
   end if;
   insert into public.courier_wallet_ledger(
    organization_id,courier_user_id,delivery_request_id,entry_type,amount_egp,
    status,description,idempotency_key,created_by,reviewed_by,reviewed_at,reversal_of
   ) values(
    v_entry.organization_id,v_entry.courier_user_id,v_entry.delivery_request_id,
    'reversal',-v_entry.amount_egp,'posted',
    'عكس حركة مالية بعد اعتماد الاعتراض: '||v_dispute.id::text,
    'wallet-dispute-reversal:'||v_dispute.id::text,
    auth.uid(),auth.uid(),now(),v_entry.id
   );
  end if;
  if v_dispute.previous_entry_status='posted' then
   -- Keep the original posted row and append the exact offset; changing the
   -- original to reversed as well would double-count the reversal.
   update public.courier_wallet_ledger
   set status='posted',reviewed_by=auth.uid(),reviewed_at=now()
   where id=v_entry.id;
  else
   -- A pending_review entry never affected the posted balance: cancel it
   -- without adding a posted reversal row.
   update public.courier_wallet_ledger
   set status='reversed',reviewed_by=auth.uid(),reviewed_at=now()
   where id=v_entry.id;
  end if;
  update public.courier_wallet_disputes
  set status='resolved_reversed',resolution_note=v_note,
   reviewed_by=auth.uid(),reviewed_at=now()
  where id=p_dispute_id;
 end if;

 begin
  perform private.queue_maaref_notification(
   v_dispute.courier_user_id,
   'courier_wallet_dispute_decision:'||p_dispute_id::text,
   'courier_wallet',
   case when p_decision='uphold' then 'تمت مراجعة اعتراض المحفظة' else 'تم تصحيح الحركة المالية بعد الاعتراض' end,
   coalesce(nullif(v_note,''),case when p_decision='uphold' then 'تمت مراجعة الحركة والإبقاء عليها.' else 'تم عكس الحركة المالية محل الاعتراض.' end),
   'courier.html#courier-wallet',
   jsonb_build_object('dispute_id',p_dispute_id,'decision',p_decision)
  );
 exception when others then
  raise warning 'Courier wallet dispute decision saved but notification failed: %',sqlerrm;
 end;
 return true;
end;
$$;

create or replace function public.review_courier_payout_request(
 p_payout_request_id uuid,p_decision text,p_note text default null
)
returns void
language plpgsql
security definer
set search_path=''
as $function$
declare
 v_request public.courier_payout_requests%rowtype;
 v_posted_balance numeric(12,2);
 v_reserved numeric(12,2);
 v_actor uuid:=auth.uid();
begin
 select * into v_request
 from public.courier_payout_requests r
 where r.id=p_payout_request_id
 for update;
 if v_request.id is null or not private.has_org_role(v_request.organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 if p_decision is null or p_decision not in ('approved','rejected','paid') then
  raise exception 'Invalid payout decision' using errcode='22023';
 end if;
 if p_decision='paid' and v_request.status='paid' then return; end if;
 if p_decision='paid' and v_request.status<>'approved' then
  raise exception 'Only an approved payout can be marked paid' using errcode='55000';
 end if;
 if p_decision in ('approved','rejected') and v_request.status<>'pending' then
  raise exception 'Only pending payout requests can be reviewed' using errcode='55000';
 end if;

 if p_decision in ('approved','paid') then
  -- Keep approval/payment serialized with company ledger postings and disputes.
  perform 1 from public.memberships m
  where m.organization_id=v_request.organization_id and m.user_id=v_request.courier_user_id
  for update;
  select coalesce(sum(l.amount_egp),0) into v_posted_balance
  from public.courier_wallet_ledger l
  where l.organization_id=v_request.organization_id
   and l.courier_user_id=v_request.courier_user_id and l.status='posted';
  select coalesce(sum(p.amount_egp),0) into v_reserved
  from public.courier_payout_requests p
  where p.organization_id=v_request.organization_id
   and p.courier_user_id=v_request.courier_user_id
   and p.status in ('pending','approved');
  if v_posted_balance-v_reserved<0 then
   raise exception 'لا يمكن اعتماد أو صرف السحب؛ الرصيد المرحّل غير كافٍ بعد الاعتراضات والحجوزات الحالية'
    using errcode='23514';
  end if;
 end if;

 update public.courier_payout_requests
 set status=p_decision,reviewer_user_id=v_actor,reviewed_at=now(),
  payout_note=coalesce(nullif(trim(p_note),''),payout_note)
 where id=p_payout_request_id;

 if p_decision='paid' then
  insert into public.courier_wallet_ledger(
   organization_id,courier_user_id,entry_type,amount_egp,status,description,
   idempotency_key,created_by,reviewed_by,reviewed_at,payout_request_id
  ) values(
   v_request.organization_id,v_request.courier_user_id,'payout',-v_request.amount_egp,
   'posted','صرف مستحقات مندوب','payout:'||v_request.id::text,
   v_actor,v_actor,now(),v_request.id
  ) on conflict do nothing;
 end if;
end;
$function$;

revoke all on function public.review_courier_payout_request(uuid,text,text) from public,anon;
grant execute on function public.review_courier_payout_request(uuid,text,text) to authenticated;
revoke all on function public.list_my_courier_wallet_entries(uuid) from public,anon;
revoke all on function public.create_my_courier_wallet_dispute(uuid,uuid,text) from public,anon;
revoke all on function public.list_my_courier_wallet_disputes() from public,anon;
revoke all on function public.list_company_courier_wallet_disputes(uuid) from public,anon;
revoke all on function public.review_company_courier_wallet_dispute(uuid,text,text) from public,anon;
grant execute on function public.list_my_courier_wallet_entries(uuid) to authenticated;
grant execute on function public.create_my_courier_wallet_dispute(uuid,uuid,text) to authenticated;
grant execute on function public.list_my_courier_wallet_disputes() to authenticated;
grant execute on function public.list_company_courier_wallet_disputes(uuid) to authenticated;
grant execute on function public.review_company_courier_wallet_dispute(uuid,text,text) to authenticated;

commit;
