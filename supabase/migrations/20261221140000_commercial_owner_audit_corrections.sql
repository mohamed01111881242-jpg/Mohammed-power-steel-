-- Correct commercial audit duplication and cover financial state transitions.
-- Feature branch only. Replayed only in disposable local Supabase CI.
begin;

-- tenant_licenses had two identical generic triggers; keep the original one.
drop trigger if exists commercial_tenant_licenses_audit on commercial.tenant_licenses;

-- Access-policy RPC writes a richer explicit event. Remove the generic trigger
-- so each policy mutation produces exactly one owner_access_policy_changed event.
drop trigger if exists commercial_owner_access_policies_audit on commercial.owner_access_policies;

-- Finance records need an audit event for inserts and state changes in addition
-- to the append-only domain ledger. Exclude free-text/payment reference fields.
create or replace function commercial.capture_financial_audit_event()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, commercial
as $$
declare
  v_id uuid;
  v_before jsonb;
  v_after jsonb;
  v_action text;
begin
  if tg_op = 'DELETE' then
    v_id := old.id;
    v_before := to_jsonb(old) - array['payment_reference','report_note','review_note'];
    v_action := lower(tg_table_name) || '.deleted';
  elsif tg_op = 'INSERT' then
    v_id := new.id;
    v_after := to_jsonb(new) - array['payment_reference','report_note','review_note'];
    v_action := lower(tg_table_name) || '.created';
  else
    v_id := new.id;
    v_before := to_jsonb(old) - array['payment_reference','report_note','review_note'];
    v_after := to_jsonb(new) - array['payment_reference','report_note','review_note'];
    v_action := lower(tg_table_name) || '.updated';
  end if;

  insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
  values (
    auth.uid(),
    v_action,
    tg_table_name,
    v_id,
    jsonb_build_object('operation',tg_op,'before',v_before,'after',v_after)
  );

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
revoke all on function commercial.capture_financial_audit_event() from public,anon,authenticated;

drop trigger if exists commercial_invoices_audit on commercial.invoices;
create trigger commercial_invoices_audit
after insert or update or delete on commercial.invoices
for each row execute function commercial.capture_financial_audit_event();

drop trigger if exists commercial_collection_reports_audit on commercial.collection_reports;
create trigger commercial_collection_reports_audit
after insert or update or delete on commercial.collection_reports
for each row execute function commercial.capture_financial_audit_event();

drop trigger if exists commercial_settlement_records_audit on commercial.settlement_records;
create trigger commercial_settlement_records_audit
after insert or update or delete on commercial.settlement_records
for each row execute function commercial.capture_financial_audit_event();

commit;
