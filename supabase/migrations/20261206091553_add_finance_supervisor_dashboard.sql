
do $migration$
declare r record; v_def text; v_old text; v_new text;
begin
 for r in
  select * from (values
   ('public.list_pending_platform_delivery_fees()','finance.read'),
   ('public.list_platform_delivery_fees()','finance.read'),
   ('public.review_platform_delivery_fee(uuid,text)','finance.manage')
  ) as x(signature,permission_key)
 loop
  v_def:=pg_get_functiondef(to_regprocedure(r.signature));
  if v_def is null then raise exception 'Function not found: %',r.signature; end if;
  v_old:='not private.is_platform_admin()';
  if position(v_old in v_def)=0 then raise exception 'Expected platform-admin guard missing in %',r.signature; end if;
  v_new:=format('not public.admin_check_platform_permission(%L)',r.permission_key);
  execute replace(v_def,v_old,v_new);
 end loop;
end
$migration$;

create or replace function public.admin_get_finance_overview()
returns jsonb
language plpgsql stable security definer set search_path=''
as $function$
declare v_fees jsonb;v_payouts jsonb;v_wallet jsonb;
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
 ) into v_fees from public.delivery_finance_ledger where party_type='platform';
 select jsonb_build_object(
  'pending_count',count(*) filter(where status='pending'),
  'approved_count',count(*) filter(where status='approved'),
  'paid_count',count(*) filter(where status='paid'),
  'pending_amount_egp',coalesce(sum(amount_egp) filter(where status in ('pending','approved')),0)
 ) into v_payouts from public.platform_courier_payout_requests;
 select jsonb_build_object(
  'entries_count',count(*),
  'bonus_total_egp',coalesce(sum(amount_egp) filter(where entry_type='bonus' and status='approved'),0),
  'deduction_total_egp',coalesce(sum(amount_egp) filter(where entry_type='deduction' and status='approved'),0)
 ) into v_wallet from public.platform_courier_wallet_ledger;
 return jsonb_build_object('delivery_fees',coalesce(v_fees,'{}'::jsonb),
  'courier_payouts',coalesce(v_payouts,'{}'::jsonb),'courier_wallet',coalesce(v_wallet,'{}'::jsonb));
end;
$function$;

create or replace function private.audit_platform_finance_change()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare v_row jsonb;v_id uuid;
begin
 v_row:=case when tg_op='DELETE' then to_jsonb(old) else to_jsonb(new) end;
 v_id:=nullif(v_row->>'id','')::uuid;
 if auth.uid() is not null then
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'platform_finance.'||lower(tg_op),tg_table_name,v_id,
   jsonb_build_object('before_status',case when tg_op='INSERT' then null else old.status end,
    'after_status',case when tg_op='DELETE' then null else new.status end,
    'amount_egp',v_row->>'amount_egp','delivery_request_id',v_row->>'delivery_request_id'));
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end;
$function$;

revoke all on function private.audit_platform_finance_change() from public,anon,authenticated;
drop trigger if exists audit_platform_finance_change on public.delivery_finance_ledger;
create trigger audit_platform_finance_change
after insert or update or delete on public.delivery_finance_ledger
for each row execute function private.audit_platform_finance_change();
