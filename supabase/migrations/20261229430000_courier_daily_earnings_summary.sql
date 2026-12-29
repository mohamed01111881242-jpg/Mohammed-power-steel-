-- Read-only daily courier earnings summary for the unified courier wallet.
-- Uses Cairo calendar days and the existing posted/approved ledger states.
create or replace function public.get_my_courier_daily_earnings(p_organization_id uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
 v_user uuid := (select auth.uid());
 v_start timestamptz := ((now() at time zone 'Africa/Cairo')::date::timestamp at time zone 'Africa/Cairo');
 v_end timestamptz := (((now() at time zone 'Africa/Cairo')::date + 1)::timestamp at time zone 'Africa/Cairo');
 v_earned numeric(12,2) := 0;
 v_deductions numeric(12,2) := 0;
 v_pending numeric(12,2) := 0;
begin
 if v_user is null then
  raise exception 'Authentication required' using errcode='42501';
 end if;
 if p_organization_id is not null then
  if not private.is_org_member(p_organization_id) then
   raise exception 'Courier company membership required' using errcode='42501';
  end if;
  select
   coalesce(sum(case when status='posted' and amount_egp>0 then amount_egp else 0 end),0),
   coalesce(sum(case when status='posted' and amount_egp<0 then abs(amount_egp) else 0 end),0),
   coalesce(sum(case when status='pending_review' then amount_egp else 0 end),0)
  into v_earned,v_deductions,v_pending
  from public.courier_wallet_ledger
  where organization_id=p_organization_id
   and courier_user_id=v_user
   and created_at>=v_start and created_at<v_end;
 else
  if not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user) then
   raise exception 'Freelance courier profile required' using errcode='42501';
  end if;
  select
   coalesce(sum(case when status in ('approved','paid') and entry_type in ('earning','bonus','adjustment') then amount_egp else 0 end),0),
   coalesce(sum(case when status in ('approved','paid') and entry_type='deduction' then amount_egp else 0 end),0),
   coalesce(sum(case when status='pending' then amount_egp else 0 end),0)
  into v_earned,v_deductions,v_pending
  from public.platform_courier_wallet_ledger
  where courier_user_id=v_user
   and created_at>=v_start and created_at<v_end;
 end if;
 return jsonb_build_object(
  'local_date',(now() at time zone 'Africa/Cairo')::date,
  'earned',v_earned,
  'deductions',v_deductions,
  'net',v_earned-v_deductions,
  'pending',v_pending,
  'currency','EGP',
  'timezone','Africa/Cairo'
 );
end;
$function$;
revoke all on function public.get_my_courier_daily_earnings(uuid) from public,anon;
grant execute on function public.get_my_courier_daily_earnings(uuid) to authenticated;
