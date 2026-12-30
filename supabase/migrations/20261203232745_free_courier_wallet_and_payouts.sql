
create table if not exists public.platform_courier_payout_requests(
 id uuid primary key default gen_random_uuid(),
 courier_user_id uuid not null references auth.users(id) on delete cascade,
 amount_egp numeric(12,2) not null check(amount_egp>0),
 note text not null default '',
 status text not null default 'pending' check(status in ('pending','approved','rejected','paid')),
 reviewed_by uuid references auth.users(id),
 reviewed_at timestamptz,
 review_note text not null default '',
 paid_at timestamptz,
 created_at timestamptz not null default now()
);
create index if not exists platform_courier_payout_status_idx on public.platform_courier_payout_requests(status,created_at desc);
alter table public.platform_courier_payout_requests enable row level security;
revoke all on public.platform_courier_payout_requests from anon,authenticated;

create or replace function public.get_my_platform_courier_wallet_summary()
returns jsonb language plpgsql stable security definer set search_path=''
as $fn$
declare v_user uuid:=(select auth.uid());v_credit numeric(12,2);v_debit numeric(12,2);v_pending numeric(12,2);v_reserved numeric(12,2);
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 select coalesce(sum(case when entry_type in ('earning','bonus','adjustment') then amount_egp else 0 end),0),
  coalesce(sum(case when entry_type='deduction' then amount_egp else 0 end),0),
  coalesce(sum(case when status='pending' then amount_egp else 0 end),0)
 into v_credit,v_debit,v_pending
 from public.platform_courier_wallet_ledger where courier_user_id=v_user and status in ('pending','approved','paid');
 select coalesce(sum(amount_egp),0) into v_reserved from public.platform_courier_payout_requests
 where courier_user_id=v_user and status in ('pending','approved','paid');
 return jsonb_build_object('posted_credit',v_credit,'posted_debit',v_debit,'pending_entries',v_pending,
  'reserved_payouts',v_reserved,'available_balance',greatest(0,v_credit-v_debit-v_reserved));
end;
$fn$;

create or replace function public.list_my_platform_courier_wallet_entries()
returns table(id uuid,entry_type text,amount_egp numeric,status text,description text,created_at timestamptz)
language sql stable security definer set search_path=''
as $fn$
 select l.id,l.entry_type,l.amount_egp,l.status,l.description,l.created_at
 from public.platform_courier_wallet_ledger l where l.courier_user_id=(select auth.uid())
 order by l.created_at desc limit 50;
$fn$;

create or replace function public.request_platform_courier_payout(p_amount_egp numeric,p_note text default '')
returns uuid language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid:=(select auth.uid());v_wallet jsonb;v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user and p.approval_status='approved') then
  raise exception 'حساب المندوب الحر غير معتمد';
 end if;
 if p_amount_egp is null or p_amount_egp<=0 then raise exception 'أدخل مبلغ سحب صحيح'; end if;
 v_wallet:=public.get_my_platform_courier_wallet_summary();
 if p_amount_egp>(v_wallet->>'available_balance')::numeric then raise exception 'الرصيد المتاح لا يكفي لهذا السحب'; end if;
 insert into public.platform_courier_payout_requests(courier_user_id,amount_egp,note)
 values(v_user,p_amount_egp,left(coalesce(p_note,''),300)) returning id into v_id;
 perform private.queue_maaref_notification(v_user,'platform-courier-payout-request:'||v_id::text,'finance',
  'تم استلام طلب سحبك','تم إرسال طلب السحب إلى إدارة معارف للمراجعة.','courier.html',
  jsonb_build_object('payout_request_id',v_id,'amount_egp',p_amount_egp));
 return v_id;
end;
$fn$;

create or replace function public.list_my_platform_courier_payouts()
returns table(id uuid,amount_egp numeric,note text,status text,review_note text,created_at timestamptz,paid_at timestamptz)
language sql stable security definer set search_path=''
as $fn$
 select p.id,p.amount_egp,p.note,p.status,p.review_note,p.created_at,p.paid_at
 from public.platform_courier_payout_requests p where p.courier_user_id=(select auth.uid())
 order by p.created_at desc limit 50;
$fn$;

create or replace function public.admin_list_platform_courier_payouts()
returns table(id uuid,courier_user_id uuid,display_name text,phone text,amount_egp numeric,note text,status text,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $fn$
begin
 if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
 return query select p.id,p.courier_user_id,c.display_name,c.phone,p.amount_egp,p.note,p.status,p.created_at
 from public.platform_courier_payout_requests p join public.platform_courier_profiles c on c.user_id=p.courier_user_id
 order by case p.status when 'pending' then 0 when 'approved' then 1 else 2 end,p.created_at desc limit 100;
end;
$fn$;

create or replace function public.admin_review_platform_courier_payout(
 p_payout_id uuid,p_decision text,p_note text default ''
) returns jsonb language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid;v_amount numeric(12,2);v_status text;
begin
 if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
 if p_decision not in ('approved','rejected','paid') then raise exception 'Invalid decision'; end if;
 select courier_user_id,amount_egp,status into v_user,v_amount,v_status from public.platform_courier_payout_requests where id=p_payout_id for update;
 if v_user is null then raise exception 'طلب السحب غير موجود'; end if;
 if (p_decision in ('approved','rejected') and v_status<>'pending') or (p_decision='paid' and v_status<>'approved') then
  raise exception 'حالة طلب السحب لا تسمح بهذا القرار';
 end if;
 update public.platform_courier_payout_requests set status=p_decision,reviewed_by=(select auth.uid()),reviewed_at=now(),
  review_note=left(coalesce(p_note,''),300),paid_at=case when p_decision='paid' then now() else paid_at end
 where id=p_payout_id;
 perform private.queue_maaref_notification(v_user,'platform-courier-payout-status:'||p_payout_id::text||':'||p_decision,
  'finance',case p_decision when 'approved' then 'تمت الموافقة على طلب السحب' when 'rejected' then 'تم رفض طلب السحب' else 'تم تسجيل صرف مستحقاتك' end,
  case p_decision when 'approved' then 'تم اعتماد طلب السحب، وسيتم تحديث حالته بعد الصرف.' when 'rejected' then 'راجع إدارة معارف لمعرفة سبب الرفض.' else 'تم تسجيل صرف مبلغ السحب في حسابك.' end,
  'courier.html',jsonb_build_object('payout_request_id',p_payout_id,'amount_egp',v_amount));
 return jsonb_build_object('status',p_decision,'amount_egp',v_amount);
end;
$fn$;

create or replace function public.admin_post_platform_courier_wallet_entry(
 p_user_id uuid,p_entry_type text,p_amount_egp numeric,p_description text
) returns uuid language plpgsql security definer set search_path=''
as $fn$
declare v_id uuid;
begin
 if not private.is_platform_admin() then raise exception 'Platform admin access required' using errcode='42501'; end if;
 if p_entry_type not in ('earning','bonus','adjustment','deduction') or p_amount_egp is null or p_amount_egp<=0 then raise exception 'نوع أو مبلغ الحركة غير صحيح'; end if;
 if not exists(select 1 from public.platform_courier_profiles where user_id=p_user_id) then raise exception 'مندوب معارف غير موجود'; end if;
 insert into public.platform_courier_wallet_ledger(courier_user_id,entry_type,amount_egp,status,description)
 values(p_user_id,p_entry_type,p_amount_egp,'approved',left(coalesce(p_description,''),300)) returning id into v_id;
 perform private.queue_maaref_notification(p_user_id,'platform-courier-wallet-entry:'||v_id::text,'finance',
  'تم تحديث محفظتك','أضافت إدارة معارف حركة مالية جديدة إلى محفظتك.','courier.html',
  jsonb_build_object('entry_id',v_id,'entry_type',p_entry_type,'amount_egp',p_amount_egp));
 return v_id;
end;
$fn$;

revoke all on function public.get_my_platform_courier_wallet_summary() from public,anon;
revoke all on function public.list_my_platform_courier_wallet_entries() from public,anon;
revoke all on function public.request_platform_courier_payout(numeric,text) from public,anon;
revoke all on function public.list_my_platform_courier_payouts() from public,anon;
revoke all on function public.admin_list_platform_courier_payouts() from public,anon;
revoke all on function public.admin_review_platform_courier_payout(uuid,text,text) from public,anon;
revoke all on function public.admin_post_platform_courier_wallet_entry(uuid,text,numeric,text) from public,anon;
grant execute on function public.get_my_platform_courier_wallet_summary() to authenticated;
grant execute on function public.list_my_platform_courier_wallet_entries() to authenticated;
grant execute on function public.request_platform_courier_payout(numeric,text) to authenticated;
grant execute on function public.list_my_platform_courier_payouts() to authenticated;
grant execute on function public.admin_list_platform_courier_payouts() to authenticated;
grant execute on function public.admin_review_platform_courier_payout(uuid,text,text) to authenticated;
grant execute on function public.admin_post_platform_courier_wallet_entry(uuid,text,numeric,text) to authenticated;
