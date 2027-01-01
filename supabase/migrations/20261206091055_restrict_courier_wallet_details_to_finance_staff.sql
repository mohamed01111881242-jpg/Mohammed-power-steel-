
do $migration$
declare v_def text;v_oid regprocedure;
begin
 v_oid:=to_regprocedure('public.admin_get_courier_control_detail(uuid,text,uuid)');
 if v_oid is null then raise exception 'Courier detail function not found'; end if;
 v_def:=pg_get_functiondef(v_oid);
 if position('if not public.admin_check_platform_permission(''finance.read'') then' in v_def)=0 then
  v_def:=replace(v_def,
   ' result := jsonb_build_object(',
   ' if not public.admin_check_platform_permission(''finance.read'') then wallet := ''[]''::jsonb; end if;'||E'\n'||' result := jsonb_build_object(');
 end if;
 execute v_def;
end
$migration$;
