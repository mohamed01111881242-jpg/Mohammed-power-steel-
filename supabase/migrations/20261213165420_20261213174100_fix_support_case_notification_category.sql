
do $$
declare v_def text;
begin
  select pg_get_functiondef('public.create_support_case(text,text,text,text,text,uuid,text)'::regprocedure) into v_def;
  v_def:=replace(v_def,',''support_case'',',',''system'',');
  execute v_def;
end $$;
