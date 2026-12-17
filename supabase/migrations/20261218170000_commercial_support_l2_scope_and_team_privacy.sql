-- Level-2 technicians can handle escalated cases across their authorized scope; keep team rosters scope-limited.
begin;
create or replace function private.commercial_support_can_access_case(p_case_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select private.is_platform_admin() or exists(
  select 1 from commercial.support_cases c
  join commercial.support_staff s on s.user_id=auth.uid() and s.is_active and 'view'=any(s.capabilities)
  where c.id=p_case_id
   and (s.scope_type='all'
     or (s.scope_type='tenant' and c.target_type='tenant' and c.tenant_id=s.scope_id)
     or (s.scope_type='reseller' and c.target_type='reseller' and c.reseller_id=s.scope_id))
   and (s.support_level>=2 or c.assigned_to=auth.uid())
 );
$$;
revoke all on function private.commercial_support_can_access_case(uuid) from public,anon,authenticated;

create or replace function public.commercial_support_dashboard()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_result jsonb;v_level smallint;v_scope text;v_scope_id uuid;
begin
 if auth.uid() is null or not private.commercial_support_is_staff() then raise exception 'commercial support staff access required' using errcode='42501'; end if;
 select support_level,scope_type,scope_id into v_level,v_scope,v_scope_id from commercial.support_staff where user_id=auth.uid() and is_active;
 select jsonb_build_object(
  'cases',coalesce((select jsonb_agg(jsonb_build_object(
   'case_id',c.id,'target_type',c.target_type,'tenant_id',c.tenant_id,'reseller_id',c.reseller_id,
   'company_name',coalesce(t.display_name,r.legal_name),'requester_user_id',c.requester_user_id,
   'subject',c.subject,'category',c.category,'priority',c.priority,'status',c.status,'department',c.department,
   'assigned_to',c.assigned_to,'sla_due_at',c.sla_due_at,'created_at',c.created_at,'updated_at',c.updated_at,
   'last_message',(select m.body from commercial.support_case_messages m where m.case_id=c.id and not m.is_internal order by m.created_at desc limit 1)
  ) order by case c.priority when 'critical' then 0 when 'high' then 1 when 'normal' then 2 else 3 end,c.created_at)
   from commercial.support_cases c left join commercial.business_tenants t on t.id=c.tenant_id left join commercial.resellers r on r.id=c.reseller_id
   where private.commercial_support_can_access_case(c.id)),'[]'::jsonb),
  'staff',case when v_level=3 or private.is_platform_admin() then coalesce((select jsonb_agg(jsonb_build_object('user_id',s.user_id,'support_level',s.support_level,'is_active',s.is_active,'scope_type',s.scope_type,'scope_id',s.scope_id,'capabilities',s.capabilities) order by s.support_level,s.created_at)
   from commercial.support_staff s where private.is_platform_admin() or s.scope_type='all' or (s.scope_type=v_scope and s.scope_id=v_scope_id)),'[]'::jsonb) else '[]'::jsonb end,
  'metrics',jsonb_build_object('open_cases',(select count(*) from commercial.support_cases c where private.commercial_support_can_access_case(c.id) and c.status not in ('resolved','closed')),
   'critical_cases',(select count(*) from commercial.support_cases c where private.commercial_support_can_access_case(c.id) and c.priority='critical' and c.status not in ('resolved','closed')),
   'overdue_cases',(select count(*) from commercial.support_cases c where private.commercial_support_can_access_case(c.id) and c.sla_due_at<now() and c.status not in ('resolved','closed')))
 ) into v_result;
 return v_result;
end $$;
revoke all on function public.commercial_support_dashboard() from public,anon,authenticated;
grant execute on function public.commercial_support_dashboard() to authenticated;
commit;
