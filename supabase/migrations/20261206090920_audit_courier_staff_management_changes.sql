
create or replace function private.audit_courier_admin_table_change()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
declare
 v_old jsonb; v_new jsonb; v_entity uuid;
begin
 if tg_op<>'INSERT' then
  v_old:=to_jsonb(old)-'phone'-'vehicle_plate'-'email'-'current_latitude'-'current_longitude'-'display_name';
 end if;
 if tg_op<>'DELETE' then
  v_new:=to_jsonb(new)-'phone'-'vehicle_plate'-'email'-'current_latitude'-'current_longitude'-'display_name';
 end if;
 v_entity:=coalesce(
  nullif(coalesce(v_new,v_old)->>'id','')::uuid,
  nullif(coalesce(v_new,v_old)->>'user_id','')::uuid,
  nullif(coalesce(v_new,v_old)->>'courier_user_id','')::uuid
 );
 if auth.uid() is not null then
  insert into public.platform_admin_audit_log(actor_user_id,action,entity_type,entity_id,details)
  values(auth.uid(),'courier_admin.'||tg_table_name||'.'||lower(tg_op),tg_table_name,v_entity,
   jsonb_build_object('before',v_old,'after',v_new,'source','supervisor_or_admin'));
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end;
$function$;

revoke all on function private.audit_courier_admin_table_change() from public,anon,authenticated;

do $migration$
declare t text;
begin
 foreach t in array array[
  'platform_courier_profiles',
  'platform_courier_leave_requests',
  'platform_courier_payout_requests',
  'platform_courier_wallet_ledger',
  'delivery_courier_profiles'
 ] loop
  execute format('drop trigger if exists audit_courier_admin_change on public.%I',t);
  execute format('create trigger audit_courier_admin_change after insert or update or delete on public.%I for each row execute function private.audit_courier_admin_table_change()',t);
 end loop;
end
$migration$;
