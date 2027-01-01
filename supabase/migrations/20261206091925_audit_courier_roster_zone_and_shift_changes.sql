
do $audit$
declare t text;
begin
 foreach t in array array[
  'courier_start_assignments',
  'courier_zone_groups',
  'courier_zone_group_members',
  'courier_operating_zones',
  'courier_shift_requests'
 ] loop
  execute format('drop trigger if exists audit_courier_admin_change on public.%I',t);
  execute format('create trigger audit_courier_admin_change after insert or update or delete on public.%I for each row execute function private.audit_courier_admin_table_change()',t);
 end loop;
end
$audit$;
