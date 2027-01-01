
do $$
declare v_def text;
begin
  select pg_get_functiondef('public.create_support_case(text,text,text,text,text,uuid,text)'::regprocedure) into v_def;
  v_def:=replace(v_def,
    'from public.platform_admins a' || chr(10) || '    order by',
    'from public.platform_admins a join auth.users u on u.id=a.user_id' || chr(10) ||
    '    where lower(u.email)=''mohamed01111881242@gmail.com''' || chr(10) || '    order by');
  execute v_def;

  select pg_get_functiondef('public.support_transfer_case(uuid,uuid,text)'::regprocedure) into v_def;
  v_def:=replace(v_def,
    'select 1 from public.platform_admins a where a.user_id=p_new_assignee',
    'select 1 from public.platform_admins a join auth.users u on u.id=a.user_id where a.user_id=p_new_assignee and lower(u.email)=''mohamed01111881242@gmail.com''');
  execute v_def;

  select pg_get_functiondef('public.support_list_agents()'::regprocedure) into v_def;
  v_def:=replace(v_def,
    'from public.platform_admins a' || chr(10) || '  join auth.users u on u.id=a.user_id',
    'from public.platform_admins a' || chr(10) || '  join auth.users u on u.id=a.user_id and lower(u.email)=''mohamed01111881242@gmail.com''');
  execute v_def;

  select pg_get_functiondef('private.escalate_overdue_support_cases()'::regprocedure) into v_def;
  v_def:=replace(v_def,
    'select user_id from public.platform_admins',
    'select a.user_id from public.platform_admins a join auth.users u on u.id=a.user_id where lower(u.email)=''mohamed01111881242@gmail.com''');
  execute v_def;
end $$;
