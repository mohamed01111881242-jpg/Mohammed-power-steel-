-- Restore the privileged finance implementation before moving it out of
-- the exposed API schema. The hosted database already has this implementation
-- in private.admin_get_finance_overview(); this source is required for clean replay.

CREATE OR REPLACE FUNCTION public.admin_get_finance_overview()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
declare
  v_fees jsonb;
  v_payouts jsonb;
  v_wallet jsonb;
begin
  if auth.uid() is null or not public.admin_check_platform_permission('finance.read') then
    raise exception 'Finance read permission required' using errcode='42501';
  end if;

  select jsonb_build_object(
    'pending_count',count(*) filter(where status='pending_review'),
    'disputed_count',count(*) filter(where status='disputed'),
    'pending_amount_egp',coalesce(sum(amount_egp) filter(where status='pending_review'),0),
    'posted_count',count(*) filter(where status='posted'),
    'posted_amount_egp',coalesce(sum(amount_egp) filter(where status='posted'),0)
  ) into v_fees
  from public.delivery_finance_ledger
  where party_type='platform';

  select jsonb_build_object(
    'pending_count',count(*) filter(where status='pending'),
    'approved_count',count(*) filter(where status='approved'),
    'paid_count',count(*) filter(where status='paid'),
    'pending_amount_egp',coalesce(sum(amount_egp) filter(where status in ('pending','approved')),0)
  ) into v_payouts
  from public.platform_courier_payout_requests;

  select jsonb_build_object(
    'entries_count',count(*),
    'bonus_total_egp',coalesce(sum(amount_egp) filter(where entry_type='bonus' and status='approved'),0),
    'deduction_total_egp',coalesce(sum(amount_egp) filter(where entry_type='deduction' and status='approved'),0)
  ) into v_wallet
  from public.platform_courier_wallet_ledger;

  return jsonb_build_object(
    'delivery_fees',coalesce(v_fees,'{}'::jsonb),
    'courier_payouts',coalesce(v_payouts,'{}'::jsonb),
    'courier_wallet',coalesce(v_wallet,'{}'::jsonb)
  );
end;
$function$;

-- Keep the privileged finance implementation outside the exposed API schema.
ALTER FUNCTION public.admin_get_finance_overview() SET SCHEMA private;

REVOKE ALL ON FUNCTION private.admin_get_finance_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.admin_get_finance_overview() TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_get_finance_overview()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.admin_get_finance_overview();
$function$;

REVOKE ALL ON FUNCTION public.admin_get_finance_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_get_finance_overview() TO authenticated;
