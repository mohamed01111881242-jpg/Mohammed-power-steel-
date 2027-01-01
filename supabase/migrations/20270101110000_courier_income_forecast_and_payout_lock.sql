-- Data-backed courier income projection and concurrency-safe platform payout reservation.
begin;

-- Pending earnings are visible but never spendable until management approves them.
create or replace function public.get_my_platform_courier_wallet_summary()
returns jsonb
language plpgsql
stable
security definer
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
  coalesce(sum(case when entry_type in ('earning','bonus','adjustment') then amount_egp else 0 end)
   filter(where status in ('approved','paid')),0),
  coalesce(sum(case when entry_type='deduction' then amount_egp else 0 end)
   filter(where status in ('approved','paid')),0),
  coalesce(sum(amount_egp) filter(where status='pending'),0)
 into v_credit,v_debit,v_pending
 from public.platform_courier_wallet_ledger
 where courier_user_id=v_user and status in ('pending','approved','paid');

 select coalesce(sum(amount_egp),0) into v_reserved
 from public.platform_courier_payout_requests
 where courier_user_id=v_user and status in ('pending','approved','paid');

 return jsonb_build_object(
  'posted_credit',v_credit,'posted_debit',v_debit,'pending_entries',v_pending,
  'reserved_payouts',v_reserved,
  'available_balance',greatest(0,v_credit-v_debit-v_reserved)
 );
end;
$$;
revoke all on function public.get_my_platform_courier_wallet_summary() from public,anon;
grant execute on function public.get_my_platform_courier_wallet_summary() to authenticated;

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
  coalesce(sum(case when entry_type in ('earning','bonus','adjustment') then amount_egp else 0 end),0),
  coalesce(sum(case when entry_type='deduction' then amount_egp else 0 end),0)
 into v_credit,v_debit
 from public.platform_courier_wallet_ledger
 where courier_user_id=new.courier_user_id
  and status in ('approved','paid');

 select coalesce(sum(amount_egp),0) into v_reserved
 from public.platform_courier_payout_requests
 where courier_user_id=new.courier_user_id
  and status in ('pending','approved','paid');

 if new.amount_egp>greatest(0,v_credit-v_debit-v_reserved) then
  raise exception 'الرصيد المتاح لا يكفي لهذا السحب بعد احتساب طلبات السحب الأخرى'
   using errcode='23514';
 end if;
 return new;
end;
$$;

drop trigger if exists platform_courier_payout_balance_guard on public.platform_courier_payout_requests;
create trigger platform_courier_payout_balance_guard
before insert on public.platform_courier_payout_requests
for each row execute function private.guard_platform_courier_payout_balance();

-- Serialize ledger postings with payout requests so a simultaneous debit cannot race a withdrawal.
create or replace function private.lock_platform_courier_wallet_ledger()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare v_user uuid;
begin
 if tg_op='DELETE' then
  v_user:=old.courier_user_id;
 else
  v_user:=new.courier_user_id;
 end if;
 if v_user is not null then
  perform pg_advisory_xact_lock(hashtextextended(v_user::text,0));
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end;
$$;

drop trigger if exists platform_courier_wallet_ledger_lock on public.platform_courier_wallet_ledger;
create trigger platform_courier_wallet_ledger_lock
before insert or update or delete on public.platform_courier_wallet_ledger
for each row execute function private.lock_platform_courier_wallet_ledger();

create or replace function private.lock_company_courier_wallet_ledger()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare v_org uuid;v_user uuid;
begin
 if tg_op='DELETE' then
  v_org:=old.organization_id;v_user:=old.courier_user_id;
 else
  v_org:=new.organization_id;v_user:=new.courier_user_id;
 end if;
 if v_org is not null and v_user is not null then
  perform 1 from public.memberships m
  where m.organization_id=v_org and m.user_id=v_user
  for update;
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end;
$$;

drop trigger if exists company_courier_wallet_ledger_lock on public.courier_wallet_ledger;
create trigger company_courier_wallet_ledger_lock
before insert or update or delete on public.courier_wallet_ledger
for each row execute function private.lock_company_courier_wallet_ledger();

create or replace function public.get_my_courier_income_forecast(p_organization_id uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $$
declare
 v_user uuid:=auth.uid();
 v_source text;
 v_deliveries integer:=0;
 v_net numeric(12,2):=0;
 v_pending numeric(12,2):=0;
 v_daily numeric(12,2):=0;
 v_projected numeric(12,2):=0;
 v_campaigns jsonb:='[]'::jsonb;
 v_confidence text:='low';
begin
 if v_user is null then raise exception 'يجب تسجيل الدخول' using errcode='42501'; end if;

 if p_organization_id is null then
  if not exists(
   select 1 from public.platform_courier_profiles p
   where p.user_id=v_user and p.approval_status='approved'
  ) then
   raise exception 'ملف مندوب معارف الحر غير معتمد' using errcode='42501';
  end if;
  v_source:='platform';

  select count(*)::integer into v_deliveries
  from public.platform_delivery_assignments a
  where a.courier_user_id=v_user and a.status='delivered'
   and a.delivered_at>=now()-interval '30 days';

  select
   coalesce(sum(case
    when l.status in ('approved','paid') and l.entry_type in ('earning','bonus','adjustment') then l.amount_egp
    when l.status in ('approved','paid') and l.entry_type='deduction' then -l.amount_egp
    else 0 end),0),
   coalesce(sum(case when l.status='pending' then l.amount_egp else 0 end),0)
  into v_net,v_pending
  from public.platform_courier_wallet_ledger l
  where l.courier_user_id=v_user and l.created_at>=now()-interval '30 days';
 else
  if not private.is_org_member(p_organization_id)
   or not exists(select 1 from public.organizations o where o.id=p_organization_id and o.account_type='delivery_company') then
   raise exception 'عضوية شركة توصيل مطلوبة' using errcode='42501';
  end if;
  v_source:='company';

  select count(*)::integer into v_deliveries
  from public.delivery_courier_assignments a
  where a.provider_organization_id=p_organization_id
   and a.courier_user_id=v_user and a.status='delivered'
   and a.delivered_at>=now()-interval '30 days';

  select
   coalesce(sum(case when l.status='posted' and l.entry_type<>'payout' then l.amount_egp else 0 end),0),
   coalesce(sum(case when l.status='pending_review' then l.amount_egp else 0 end),0)
  into v_net,v_pending
  from public.courier_wallet_ledger l
  where l.organization_id=p_organization_id and l.courier_user_id=v_user
   and l.created_at>=now()-interval '30 days';

  select coalesce(jsonb_agg(jsonb_build_object(
    'id',c.id,'name',c.name,'starts_at',c.starts_at,'ends_at',c.ends_at,
    'target',c.target_completed_deliveries,'completed',coalesce(x.completed,0),
    'reward_egp',c.reward_egp,
    'remaining',greatest(0,c.target_completed_deliveries-coalesce(x.completed,0))
   ) order by c.ends_at),'[]'::jsonb)
  into v_campaigns
  from public.courier_incentive_campaigns c
  left join lateral (
   select count(*)::integer completed
   from public.delivery_courier_assignments a
   where a.provider_organization_id=c.organization_id
    and a.courier_user_id=v_user and a.status='delivered'
    and a.delivered_at between c.starts_at and c.ends_at
  ) x on true
  where c.organization_id=p_organization_id and c.is_active
   and c.ends_at>=now() and c.starts_at<now()+interval '30 days';
 end if;

 v_net:=round(v_net,2);
 v_pending:=round(v_pending,2);
 v_daily:=round(v_net/30,2);
 v_projected:=round(greatest(0,v_daily)*7,2);
 v_confidence:=case when v_deliveries>=20 then 'high'
  when v_deliveries>=5 then 'medium' else 'low' end;

 return jsonb_build_object(
  'source',v_source,
  'period_days',30,
  'completed_deliveries',v_deliveries,
  'historical_net_egp',v_net,
  'pending_egp',v_pending,
  'historical_daily_average_egp',v_daily,
  'estimated_next_7_days_egp',v_projected,
  'confidence',v_confidence,
  'active_campaigns',v_campaigns,
  'generated_at',now(),
  'method','إسقاط متوسط صافي الحركات المعتمدة/المرحّلة خلال آخر 30 يومًا على 7 أيام. لا يشمل الحركات المعلقة أو المكافآت المستقبلية غير المكتسبة.',
  'limitations','تقدير تاريخي وليس وعدًا بالدخل؛ لا يضمن توفر الطلبات ولا يضيف الحوافز المستقبلية. انخفاض عدد الطلبات يقلل موثوقية التقدير.'
 );
end;
$$;

revoke all on function public.get_my_courier_income_forecast(uuid) from public,anon;
grant execute on function public.get_my_courier_income_forecast(uuid) to authenticated;

commit;
