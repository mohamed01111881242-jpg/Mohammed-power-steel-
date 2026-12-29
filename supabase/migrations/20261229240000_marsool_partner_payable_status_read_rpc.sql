-- Read-only support lookup for an approved partner compensation payable.
create or replace function public.marsool_support_get_partner_payable_status(p_assistance_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
 v_assistance public.marsool_partner_assistance%rowtype;
 v_entry public.marsool_finance_ledger%rowtype;
 v_actor uuid := (select auth.uid());
 v_source_key text;
 v_audit_exists boolean;
begin
 if v_actor is null or not public.admin_check_platform_permission('support.manage') then
  raise exception 'Marsool support management permission required' using errcode='42501';
 end if;
 if p_assistance_id is null then raise exception 'Assistance id is required'; end if;
 select * into v_assistance from public.marsool_partner_assistance where id=p_assistance_id;
 if not found then raise exception 'Partner assistance not found'; end if;
 v_source_key:='marsool-partner-assistance:'||p_assistance_id::text;
 select * into v_entry from public.marsool_finance_ledger where source_key=v_source_key;
 if not found then
  return jsonb_build_object('assistance_id',p_assistance_id,'payable_exists',false,'payable_status','not_approved','cash_paid',false);
 end if;
 if v_entry.entry_kind<>'partner_compensation_payable'
  or v_entry.courier_user_id is distinct from v_assistance.selected_partner_user_id
  or v_entry.amount is distinct from v_assistance.agreed_compensation
  or v_entry.currency_code is distinct from v_assistance.currency_code
  or v_entry.terms_snapshot->>'assistance_id' is distinct from p_assistance_id::text then
  raise exception 'Payable ledger entry does not match assistance terms';
 end if;
 select exists(select 1 from public.marsool_partner_assistance_events
  where assistance_id=p_assistance_id and event_type='settlement_approved'
   and idempotency_key='marsool-partner-assistance-settlement:'||p_assistance_id::text
   and event_details->>'ledger_entry_id'=v_entry.id::text) into v_audit_exists;
 if not v_audit_exists then raise exception 'Payable entry is missing its matching immutable audit event'; end if;
 return jsonb_build_object(
  'assistance_id',p_assistance_id,'payable_exists',true,'ledger_entry_id',v_entry.id,
  'partner_user_id',v_entry.courier_user_id,'amount',v_entry.amount,'currency_code',v_entry.currency_code,
  'entry_kind',v_entry.entry_kind,'payable_status',coalesce(v_entry.terms_snapshot->>'payable_status','unknown'),
  'cash_paid',coalesce((v_entry.terms_snapshot->>'cash_paid')::boolean,false),
  'created_at',v_entry.created_at,'audit_verified',true,
  'note','Payable status only; no bank transfer or cash disbursement is asserted.'
 );
end;
$function$;
revoke all on function public.marsool_support_get_partner_payable_status(uuid) from public,anon;
grant execute on function public.marsool_support_get_partner_payable_status(uuid) to authenticated;
comment on function public.marsool_support_get_partner_payable_status(uuid) is
 'Read-only support status for an approved partner payable, cross-checking immutable audit evidence; never represents cash payout.';
