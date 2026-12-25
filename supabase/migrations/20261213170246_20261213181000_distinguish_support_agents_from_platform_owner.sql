
do $$
declare v_def text;
begin
 select pg_get_functiondef('public.support_list_agents()'::regprocedure) into v_def;
 v_def:=replace(v_def,'''support.manage''=any(s.permissions)','false');
 execute v_def;
end $$;
