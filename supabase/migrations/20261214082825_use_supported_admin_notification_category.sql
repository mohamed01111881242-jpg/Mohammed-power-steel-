
do $$
declare v_def text;
begin
 select pg_get_functiondef('public.admin_send_platform_notification(text,uuid,text,text,text,text,text[])'::regprocedure) into v_def;
 v_def:=replace(v_def, '''admin'',trim(p_title)', '''system'',trim(p_title)');
 execute v_def;
end $$;
