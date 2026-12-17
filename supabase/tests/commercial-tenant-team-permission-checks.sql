-- Structural checks for tenant member delegation and isolation.
do $$
declare v_def text;
begin
 select pg_get_functiondef('public.commercial_tenant_my_companies()'::regprocedure) into v_def;
 if v_def not like '%m.user_id=auth.uid()%' or v_def not like '%membership_status=''active''%' or v_def not like '%tenant_status%' then
  raise exception 'company directory must be scoped to the signed-in user and expose membership/tenant status';
 end if;
 select pg_get_functiondef('public.commercial_tenant_team_dashboard(uuid)'::regprocedure) into v_def;
 if v_def not like '%tenant.manage_members%' or v_def not like '%m.tenant_id=p_tenant_id%' or v_def not like '%auth.uid()%' then
  raise exception 'team dashboard must enforce tenant-scoped membership and owner delegation';
 end if;
 select pg_get_functiondef('public.commercial_tenant_invite_member(uuid,text,text)'::regprocedure) into v_def;
 if v_def not like '%tenant.manage_members%' or v_def not like '%auth.users%' or v_def not like '%commercial.audit_log%' or v_def not like '%company admins cannot modify existing admin memberships%' then
  raise exception 'member invitation must enforce delegated owner/admin permissions and audit';
 end if;
 select pg_get_functiondef('public.commercial_tenant_update_member(uuid,uuid,text,text)'::regprocedure) into v_def;
 if v_def not like '%tenant.manage_members%' or v_def not like '%v_target.member_role=''owner''%' or v_def not like '%v_actor_role=''admin''%' then
  raise exception 'member update must protect owner and admin boundaries';
 end if;
 select pg_get_functiondef('public.commercial_tenant_accept_member_invitation(uuid)'::regprocedure) into v_def;
 if v_def not like '%auth.uid()%' or v_def not like '%membership_status=''invited''%' or v_def not like '%tenant.manage_members%' then
  raise exception 'invitation acceptance must be bound to the invited account and active delegation';
 end if;
 if has_function_privilege('anon','public.commercial_tenant_invite_member(uuid,text,text)','EXECUTE')
    or has_function_privilege('anon','public.commercial_tenant_update_member(uuid,uuid,text,text)','EXECUTE')
    or has_function_privilege('anon','public.commercial_tenant_team_dashboard(uuid)','EXECUTE') then
  raise exception 'anon must not execute tenant member management RPCs';
 end if;
 if not has_function_privilege('authenticated','public.commercial_tenant_my_companies()','EXECUTE')
    or not has_function_privilege('authenticated','public.commercial_tenant_team_dashboard(uuid)','EXECUTE')
    or not has_function_privilege('authenticated','public.commercial_tenant_invite_member(uuid,text,text)','EXECUTE')
    or not has_function_privilege('authenticated','public.commercial_tenant_accept_member_invitation(uuid)','EXECUTE')
    or not has_function_privilege('authenticated','public.commercial_tenant_update_member(uuid,uuid,text,text)','EXECUTE') then
  raise exception 'authenticated tenant team RPC grants are missing';
 end if;
end $$;
