-- Commercial company support desk: scoped staff, ticket workflow, audit trail and consent records.
-- Feature branch only. Do not apply to production before isolated PostgreSQL/RLS tests.
begin;

create table if not exists commercial.support_staff (
  user_id uuid primary key references auth.users(id) on delete restrict,
  support_level smallint not null check (support_level between 1 and 3),
  is_active boolean not null default true,
  scope_type text not null default 'all' check (scope_type in ('all','tenant','reseller')),
  scope_id uuid,
  capabilities text[] not null default array['view','reply']::text[],
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((scope_type='all' and scope_id is null) or (scope_type<>'all' and scope_id is not null)),
  check (capabilities <@ array['view','reply','assign','internal_note','change_status','request_assist','manage_team']::text[])
);
alter table commercial.support_staff enable row level security;
revoke all on commercial.support_staff from public,anon,authenticated;

create table if not exists commercial.support_cases (
  id uuid primary key default gen_random_uuid(),
  target_type text not null check (target_type in ('tenant','reseller')),
  tenant_id uuid references commercial.business_tenants(id) on delete restrict,
  reseller_id uuid references commercial.resellers(id) on delete restrict,
  requester_user_id uuid not null references auth.users(id) on delete restrict,
  subject text not null check (char_length(btrim(subject)) between 4 and 160),
  category text not null default 'general',
  priority text not null default 'normal' check (priority in ('low','normal','high','critical')),
  status text not null default 'new' check (status in ('new','assigned','in_progress','waiting_company','waiting_internal','resolved','closed')),
  department text not null default 'support_l1' check (department in ('support_l1','support_l2','technical','finance','commercial_admin','product')),
  assigned_to uuid references auth.users(id) on delete set null,
  sla_due_at timestamptz not null,
  first_response_at timestamptz,
  resolved_at timestamptz,
  closed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((target_type='tenant' and tenant_id is not null and reseller_id is null) or
         (target_type='reseller' and reseller_id is not null and tenant_id is null))
);
create index if not exists commercial_support_queue_idx on commercial.support_cases(status,priority,sla_due_at,created_at);
create index if not exists commercial_support_assignee_idx on commercial.support_cases(assigned_to,status,updated_at desc);
create index if not exists commercial_support_tenant_idx on commercial.support_cases(tenant_id,updated_at desc);
create index if not exists commercial_support_reseller_idx on commercial.support_cases(reseller_id,updated_at desc);
alter table commercial.support_cases enable row level security;
revoke all on commercial.support_cases from public,anon,authenticated;

create table if not exists commercial.support_case_messages (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references commercial.support_cases(id) on delete restrict,
  sender_user_id uuid not null references auth.users(id) on delete restrict,
  sender_kind text not null check (sender_kind in ('company','reseller','staff','system')),
  body text not null check (char_length(btrim(body)) between 1 and 4000),
  is_internal boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists commercial_support_messages_case_idx on commercial.support_case_messages(case_id,created_at);
alter table commercial.support_case_messages enable row level security;
revoke all on commercial.support_case_messages from public,anon,authenticated;

create table if not exists commercial.support_case_audit (
  id bigint generated always as identity primary key,
  case_id uuid not null references commercial.support_cases(id) on delete restrict,
  actor_user_id uuid references auth.users(id) on delete set null,
  action text not null,
  before_data jsonb,
  after_data jsonb,
  reason text,
  created_at timestamptz not null default now()
);
create index if not exists commercial_support_audit_case_idx on commercial.support_case_audit(case_id,created_at desc);
alter table commercial.support_case_audit enable row level security;
revoke all on commercial.support_case_audit from public,anon,authenticated;

create or replace function commercial.prevent_support_audit_mutation()
returns trigger language plpgsql set search_path=pg_catalog
as $$ begin raise exception 'commercial support audit is append-only'; end; $$;
revoke all on function commercial.prevent_support_audit_mutation() from public,anon,authenticated;
drop trigger if exists commercial_support_audit_immutable on commercial.support_case_audit;
create trigger commercial_support_audit_immutable before update or delete on commercial.support_case_audit
for each row execute function commercial.prevent_support_audit_mutation();

create table if not exists commercial.support_assist_sessions (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references commercial.support_cases(id) on delete restrict,
  tenant_id uuid not null references commercial.business_tenants(id) on delete restrict,
  requested_by uuid not null references auth.users(id) on delete restrict,
  approved_by uuid references auth.users(id) on delete set null,
  scope_label text not null check (char_length(btrim(scope_label)) between 3 and 120),
  status text not null default 'pending' check (status in ('pending','approved','rejected','expired','revoked')),
  requested_at timestamptz not null default now(),
  starts_at timestamptz,
  expires_at timestamptz,
  decided_at timestamptz,
  check ((status='approved' and starts_at is not null and expires_at is not null and approved_by is not null) or status<>'approved')
);
alter table commercial.support_assist_sessions enable row level security;
revoke all on commercial.support_assist_sessions from public,anon,authenticated;

create or replace function private.commercial_support_is_staff()
returns boolean language sql stable security definer set search_path=''
as $$ select exists(select 1 from commercial.support_staff s where s.user_id=auth.uid() and s.is_active); $$;
revoke all on function private.commercial_support_is_staff() from public,anon,authenticated;

create or replace function private.commercial_support_can_access_case(p_case_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
 select private.is_platform_admin() or exists(
  select 1 from commercial.support_cases c
  join commercial.support_staff s on s.user_id=auth.uid() and s.is_active
  where c.id=p_case_id and 'view'=any(s.capabilities)
   and (s.scope_type='all'
     or (s.scope_type='tenant' and c.target_type='tenant' and c.tenant_id=s.scope_id)
     or (s.scope_type='reseller' and c.target_type='reseller' and c.reseller_id=s.scope_id))
   and (s.support_level=3 or c.assigned_to=auth.uid()
     or (s.support_level>=2 and c.assigned_to is null))
 );
$$;
revoke all on function private.commercial_support_can_access_case(uuid) from public,anon,authenticated;

create or replace function public.commercial_support_create_case(
 p_target_type text,p_target_id uuid,p_subject text,p_category text,p_priority text,p_message text
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_case uuid;v_tenant uuid;v_reseller uuid;v_allowed boolean:=false;v_assignee uuid;v_department text:='support_l1';
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 if char_length(btrim(coalesce(p_subject,''))) not between 4 and 160 or char_length(btrim(coalesce(p_message,''))) not between 1 and 4000 then
  raise exception 'subject or message length is invalid' using errcode='22023';
 end if;
 if p_priority not in ('low','normal','high','critical') then raise exception 'invalid priority' using errcode='22023'; end if;
 if p_target_type='tenant' then
  select t.id into v_tenant from commercial.business_tenants t
  join commercial.tenant_memberships m on m.tenant_id=t.id
  where t.id=p_target_id and m.user_id=auth.uid() and m.membership_status='active' and m.member_role in ('owner','admin');
  v_allowed:=v_tenant is not null;
 elsif p_target_type='reseller' then
  select r.id into v_reseller from commercial.resellers r where r.id=p_target_id and r.owner_user_id=auth.uid();
  v_allowed:=v_reseller is not null;
 else raise exception 'invalid support target' using errcode='22023';
 end if;
 if not v_allowed then raise exception 'company owner/admin or reseller owner access required' using errcode='42501'; end if;
 insert into commercial.support_cases(target_type,tenant_id,reseller_id,requester_user_id,subject,category,priority,department,sla_due_at)
 values(p_target_type,v_tenant,v_reseller,auth.uid(),btrim(p_subject),left(btrim(coalesce(p_category,'general')),80),p_priority,v_department,
  now()+case p_priority when 'critical' then interval '5 minutes' when 'high' then interval '15 minutes' when 'low' then interval '2 hours' else interval '30 minutes' end)
 returning id into v_case;
 select s.user_id into v_assignee from commercial.support_staff s
 where s.is_active and 'view'=any(s.capabilities)
  and (s.scope_type='all' or (s.scope_type='tenant' and p_target_type='tenant' and s.scope_id=p_target_id)
    or (s.scope_type='reseller' and p_target_type='reseller' and s.scope_id=p_target_id))
 order by (select count(*) from commercial.support_cases c where c.assigned_to=s.user_id and c.status not in ('resolved','closed')),
  s.support_level,s.created_at
 for update of s skip locked limit 1;
 if v_assignee is not null then
  update commercial.support_cases set assigned_to=v_assignee,status='assigned' where id=v_case;
 end if;
 insert into commercial.support_case_messages(case_id,sender_user_id,sender_kind,body)
 values(v_case,auth.uid(),case when p_target_type='tenant' then 'company' else 'reseller' end,btrim(p_message));
 insert into commercial.support_case_audit(case_id,actor_user_id,action,after_data,reason)
 values(v_case,auth.uid(),'case_created',jsonb_build_object('target_type',p_target_type,'target_id',p_target_id,'priority',p_priority,'assigned_to',v_assignee),'تم إنشاء تذكرة دعم');
 if v_assignee is not null then
  perform private.queue_maaref_notification(v_assignee,'commercial_support_assigned:'||v_case::text,'system','تذكرة دعم تجاري جديدة','تم إسناد تذكرة جديدة إليك: '||left(btrim(p_subject),160),'commercial-support.html',jsonb_build_object('case_id',v_case,'target_type',p_target_type));
 end if;
 if p_priority='critical' then
  perform private.queue_maaref_notification(a.user_id,'commercial_support_critical:'||v_case::text,'system','بلاغ تجاري حرج','يوجد بلاغ تجاري حرج يحتاج متابعة عاجلة: '||left(btrim(p_subject),160),'commercial-support.html',jsonb_build_object('case_id',v_case))
  from public.platform_admins a;
 end if;
 return v_case;
end;
$$;


create or replace function public.commercial_support_my_cases()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'case_id',c.id,'target_type',c.target_type,'tenant_id',c.tenant_id,'reseller_id',c.reseller_id,
  'company_name',coalesce(t.display_name,r.legal_name),'subject',c.subject,'category',c.category,
  'priority',c.priority,'status',c.status,'assigned_to',c.assigned_to,'sla_due_at',c.sla_due_at,
  'created_at',c.created_at,'updated_at',c.updated_at,
  'last_message',(select m.body from commercial.support_case_messages m where m.case_id=c.id and not m.is_internal order by m.created_at desc limit 1)
 ) order by c.updated_at desc),'[]'::jsonb) into v_result
 from commercial.support_cases c
 left join commercial.business_tenants t on t.id=c.tenant_id
 left join commercial.resellers r on r.id=c.reseller_id
 where c.requester_user_id=auth.uid()
  or exists(select 1 from commercial.tenant_memberships m where m.tenant_id=c.tenant_id and m.user_id=auth.uid() and m.membership_status='active' and m.member_role in ('owner','admin'))
  or exists(select 1 from commercial.resellers x where x.id=c.reseller_id and x.owner_user_id=auth.uid());
 return v_result;
end;
$$;

create or replace function public.commercial_support_pending_assist()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'session_id',s.id,'case_id',s.case_id,'tenant_id',s.tenant_id,'company_name',t.display_name,
  'subject',c.subject,'scope_label',s.scope_label,'requested_at',s.requested_at,
  'requested_by',s.requested_by,'status',s.status
 ) order by s.requested_at desc),'[]'::jsonb) into v_result
 from commercial.support_assist_sessions s
 join commercial.support_cases c on c.id=s.case_id
 join commercial.business_tenants t on t.id=s.tenant_id
 where s.status='pending'
  and exists(select 1 from commercial.tenant_memberships m where m.tenant_id=s.tenant_id and m.user_id=auth.uid() and m.membership_status='active' and m.member_role in ('owner','admin'));
 return v_result;
end;
$$;

create or replace function public.commercial_support_dashboard()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_result jsonb;
begin
 if auth.uid() is null or not private.commercial_support_is_staff() then raise exception 'commercial support staff access required' using errcode='42501'; end if;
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
  'me',(select jsonb_build_object('support_level',s.support_level,'capabilities',s.capabilities,'scope_type',s.scope_type,'scope_id',s.scope_id) from commercial.support_staff s where s.user_id=auth.uid() and s.is_active limit 1),
  'staff',coalesce((select jsonb_agg(jsonb_build_object('user_id',s.user_id,'support_level',s.support_level,'is_active',s.is_active,'scope_type',s.scope_type,'scope_id',s.scope_id,'capabilities',s.capabilities) order by s.support_level,s.created_at)
   from commercial.support_staff s where s.is_active and exists(select 1 from commercial.support_staff me where me.user_id=auth.uid() and me.is_active and me.support_level=3 and 'manage_team'=any(me.capabilities))
    and exists(select 1 from commercial.support_staff me where me.user_id=auth.uid() and me.is_active and (me.scope_type='all' or (me.scope_type=s.scope_type and me.scope_id=s.scope_id)))),'[]'::jsonb)
 ) into v_result;
 return v_result;
end;
$$;


create or replace function public.commercial_support_list_staff(p_case_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_case commercial.support_cases%rowtype;v_result jsonb;
begin
 if not private.commercial_support_can_access_case(p_case_id) and not private.is_platform_admin() then
  raise exception 'support case access denied' using errcode='42501';
 end if;
 select * into v_case from commercial.support_cases where id=p_case_id;
 if not private.is_platform_admin() and not exists(select 1 from commercial.support_staff s where s.user_id=auth.uid() and s.is_active and s.support_level>=2 and 'assign'=any(s.capabilities)) then
  raise exception 'assignment permission required' using errcode='42501';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('user_id',s.user_id,'support_level',s.support_level,'scope_type',s.scope_type,'scope_id',s.scope_id) order by s.support_level,s.created_at),'[]'::jsonb)
 into v_result from commercial.support_staff s
 where s.is_active and (s.scope_type='all'
  or (s.scope_type='tenant' and v_case.target_type='tenant' and s.scope_id=v_case.tenant_id)
  or (s.scope_type='reseller' and v_case.target_type='reseller' and s.scope_id=v_case.reseller_id));
 return v_result;
end;
$$;
revoke all on function public.commercial_support_list_staff(uuid) from public,anon,authenticated;
grant execute on function public.commercial_support_list_staff(uuid) to authenticated;

create or replace function public.commercial_support_case_thread(p_case_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_case commercial.support_cases%rowtype;v_is_requester boolean;v_is_staff boolean;v_result jsonb;
begin
 select * into v_case from commercial.support_cases where id=p_case_id;
 if not found then raise exception 'support case not found' using errcode='22023'; end if;
 v_is_requester:=v_case.requester_user_id=auth.uid()
  or exists(select 1 from commercial.tenant_memberships m where m.tenant_id=v_case.tenant_id and m.user_id=auth.uid() and m.membership_status='active' and m.member_role in ('owner','admin'))
  or exists(select 1 from commercial.resellers r where r.id=v_case.reseller_id and r.owner_user_id=auth.uid());
 v_is_staff:=private.commercial_support_can_access_case(p_case_id) or private.is_platform_admin();
 if not v_is_requester and not v_is_staff then raise exception 'support case access denied' using errcode='42501'; end if;
 select jsonb_build_object(
  'case',jsonb_build_object('case_id',v_case.id,'target_type',v_case.target_type,'tenant_id',v_case.tenant_id,'reseller_id',v_case.reseller_id,'subject',v_case.subject,'priority',v_case.priority,'status',v_case.status,'department',v_case.department,'assigned_to',v_case.assigned_to,'sla_due_at',v_case.sla_due_at),
  'messages',coalesce((select jsonb_agg(jsonb_build_object('sender_user_id',m.sender_user_id,'sender_kind',m.sender_kind,'body',m.body,'is_internal',m.is_internal,'created_at',m.created_at) order by m.created_at)
    from commercial.support_case_messages m where m.case_id=p_case_id and (v_is_staff or not m.is_internal)),'[]'::jsonb),
  'audit',case when v_is_staff then coalesce((select jsonb_agg(jsonb_build_object('actor_user_id',a.actor_user_id,'action',a.action,'before_data',a.before_data,'after_data',a.after_data,'reason',a.reason,'created_at',a.created_at) order by a.created_at desc)
    from commercial.support_case_audit a where a.case_id=p_case_id),'[]'::jsonb) else '[]'::jsonb end,
  'assist_sessions',case when v_is_staff or private.is_platform_admin() then coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'status',x.status,'scope_label',x.scope_label,'requested_at',x.requested_at,'starts_at',x.starts_at,'expires_at',x.expires_at) order by x.requested_at desc)
    from commercial.support_assist_sessions x where x.case_id=p_case_id),'[]'::jsonb) else '[]'::jsonb end
 ) into v_result;
 return v_result;
end;
$$;

create or replace function public.commercial_support_reply_case(p_case_id uuid,p_body text,p_is_internal boolean default false)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_case commercial.support_cases%rowtype;v_staff boolean;v_kind text;v_message uuid;
begin
 if auth.uid() is null or char_length(btrim(coalesce(p_body,''))) not between 1 and 4000 then raise exception 'authentication and valid message required' using errcode='22023'; end if;
 select * into v_case from commercial.support_cases where id=p_case_id for update;
 if not found then raise exception 'support case not found' using errcode='22023'; end if;
 v_staff:=private.commercial_support_can_access_case(p_case_id) or private.is_platform_admin();
 if v_staff then
  if not private.is_platform_admin() and not exists(select 1 from commercial.support_staff s where s.user_id=auth.uid() and s.is_active and 'reply'=any(s.capabilities)) then raise exception 'reply permission required' using errcode='42501'; end if;
  if p_is_internal and not (private.is_platform_admin() or exists(select 1 from commercial.support_staff s where s.user_id=auth.uid() and s.is_active and s.support_level>=2 and 'internal_note'=any(s.capabilities))) then
   raise exception 'internal notes require level 2 or 3 support permission' using errcode='42501';
  end if;
  v_kind:='staff';
 elsif p_is_internal then raise exception 'requesters cannot create internal notes' using errcode='42501';
 elsif not (v_case.requester_user_id=auth.uid()
   or exists(select 1 from commercial.tenant_memberships m where m.tenant_id=v_case.tenant_id and m.user_id=auth.uid() and m.membership_status='active' and m.member_role in ('owner','admin'))
   or exists(select 1 from commercial.resellers r where r.id=v_case.reseller_id and r.owner_user_id=auth.uid())) then
  raise exception 'support case access denied' using errcode='42501';
 else v_kind:=case when v_case.target_type='tenant' then 'company' else 'reseller' end;
 end if;
 insert into commercial.support_case_messages(case_id,sender_user_id,sender_kind,body,is_internal)
 values(p_case_id,auth.uid(),v_kind,btrim(p_body),coalesce(p_is_internal,false)) returning id into v_message;
 update commercial.support_cases set updated_at=now(),
  first_response_at=case when first_response_at is null and v_staff and not p_is_internal then now() else first_response_at end
 where id=p_case_id;
 if v_staff and not p_is_internal then
  perform private.queue_maaref_notification(v_case.requester_user_id,'commercial_support_reply:'||v_message::text,'system','رد جديد من دعم معارف','تم الرد على تذكرتك التجارية: '||left(btrim(p_body),180),'commercial-company-support.html',jsonb_build_object('case_id',p_case_id));
 elsif not v_staff and v_case.assigned_to is not null then
  perform private.queue_maaref_notification(v_case.assigned_to,'commercial_support_customer_reply:'||v_message::text,'system','رد جديد من الشركة','تمت إضافة رد جديد إلى تذكرة تجارية تتابعها: '||left(btrim(p_body),180),'commercial-support.html',jsonb_build_object('case_id',p_case_id));
 end if;
 insert into commercial.support_case_audit(case_id,actor_user_id,action,after_data)
 values(p_case_id,auth.uid(),case when p_is_internal then 'internal_note_added' else 'message_added' end,jsonb_build_object('message_id',v_message,'sender_kind',v_kind));
 return v_message;
end;
$$;

create or replace function public.commercial_support_assign_case(p_case_id uuid,p_assignee uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare v_case commercial.support_cases%rowtype;v_level smallint;v_scope text;v_scope_id uuid;
begin
 if not private.is_platform_admin() and not exists(select 1 from commercial.support_staff s where s.user_id=auth.uid() and s.is_active and s.support_level>=2 and 'assign'=any(s.capabilities)) then
  raise exception 'level 2 or 3 assignment permission required' using errcode='42501';
 end if;
 select * into v_case from commercial.support_cases where id=p_case_id for update;
 if not found or not private.commercial_support_can_access_case(p_case_id) and not private.is_platform_admin() then raise exception 'support case access denied' using errcode='42501'; end if;
 if p_assignee is not null then
  select support_level,scope_type,scope_id into v_level,v_scope,v_scope_id from commercial.support_staff where user_id=p_assignee and is_active;
  if not found then raise exception 'target support employee is not active' using errcode='22023'; end if;
  if not (v_scope='all' or (v_scope='tenant' and v_case.target_type='tenant' and v_scope_id=v_case.tenant_id) or (v_scope='reseller' and v_case.target_type='reseller' and v_scope_id=v_case.reseller_id)) then
   raise exception 'target employee is outside this support scope' using errcode='42501';
  end if;
 end if;
 update commercial.support_cases set assigned_to=p_assignee,status=case when p_assignee is null then 'new' else 'assigned' end,updated_at=now() where id=p_case_id;
 insert into commercial.support_case_audit(case_id,actor_user_id,action,before_data,after_data,reason)
 values(p_case_id,auth.uid(),'assignment_changed',jsonb_build_object('assigned_to',v_case.assigned_to),jsonb_build_object('assigned_to',p_assignee),nullif(btrim(coalesce(p_reason,'')),''));
 if p_assignee is not null then perform private.queue_maaref_notification(p_assignee,'commercial_support_assigned:'||p_case_id::text||':'||now()::text,'system','تم إسناد تذكرة تجارية إليك','تم إسناد تذكرة تجارية إليك للمتابعة.','commercial-support.html',jsonb_build_object('case_id',p_case_id)); end if;
end;
$$;

create or replace function public.commercial_support_set_case_status(p_case_id uuid,p_status text,p_reason text default null)
returns void language plpgsql security definer set search_path=''
as $$
declare v_case commercial.support_cases%rowtype;v_level smallint;
begin
 if p_status not in ('in_progress','waiting_company','waiting_internal','resolved','closed') then raise exception 'invalid support status' using errcode='22023'; end if;
 select * into v_case from commercial.support_cases where id=p_case_id for update;
 if not found or not private.commercial_support_can_access_case(p_case_id) and not private.is_platform_admin() then raise exception 'support case access denied' using errcode='42501'; end if;
 select support_level into v_level from commercial.support_staff where user_id=auth.uid() and is_active and 'change_status'=any(capabilities);
 if v_level is null and not private.is_platform_admin() then raise exception 'status-change permission required' using errcode='42501'; end if;
 if p_status='waiting_internal' and coalesce(v_level,0)<2 and not private.is_platform_admin() then raise exception 'internal escalation requires level 2 or 3' using errcode='42501'; end if;
 update commercial.support_cases set status=p_status,updated_at=now(),
  resolved_at=case when p_status in ('resolved','closed') then coalesce(resolved_at,now()) else null end,
  closed_at=case when p_status='closed' then now() else closed_at end
 where id=p_case_id;
 insert into commercial.support_case_audit(case_id,actor_user_id,action,before_data,after_data,reason)
 values(p_case_id,auth.uid(),'status_changed',jsonb_build_object('status',v_case.status),jsonb_build_object('status',p_status),nullif(btrim(coalesce(p_reason,'')),''));
end;
$$;

create or replace function public.commercial_support_request_assist(p_case_id uuid,p_scope_label text)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_case commercial.support_cases%rowtype;v_id uuid;
begin
 if not private.commercial_support_can_access_case(p_case_id) and not private.is_platform_admin() then raise exception 'support case access denied' using errcode='42501'; end if;
 select * into v_case from commercial.support_cases where id=p_case_id;
 if v_case.target_type<>'tenant' then raise exception 'assisted access is currently limited to direct company workspaces' using errcode='22023'; end if;
 if not private.is_platform_admin() and not exists(select 1 from commercial.support_staff s where s.user_id=auth.uid() and s.is_active and s.support_level>=2 and 'request_assist'=any(s.capabilities)) then raise exception 'level 2 or 3 assist permission required' using errcode='42501'; end if;
 if char_length(btrim(coalesce(p_scope_label,''))) not between 3 and 120 then raise exception 'a clear assistance scope is required' using errcode='22023'; end if;
 insert into commercial.support_assist_sessions(case_id,tenant_id,requested_by,scope_label)
 values(p_case_id,v_case.tenant_id,auth.uid(),btrim(p_scope_label)) returning id into v_id;
 insert into commercial.support_case_audit(case_id,actor_user_id,action,after_data,reason)
 values(p_case_id,auth.uid(),'assist_consent_requested',jsonb_build_object('session_id',v_id,'scope_label',p_scope_label),'طلب موافقة دخول مساعد');
 return v_id;
end;
$$;

create or replace function public.commercial_support_decide_assist(p_session_id uuid,p_approve boolean)
returns void language plpgsql security definer set search_path=''
as $$
declare v_session commercial.support_assist_sessions%rowtype;v_case_id uuid;v_allowed boolean:=false;
begin
 select * into v_session from commercial.support_assist_sessions where id=p_session_id for update;
 if not found or v_session.status<>'pending' then raise exception 'pending assistance request not found' using errcode='22023'; end if;
 select c.id into v_case_id from commercial.support_cases c where c.id=v_session.case_id;
 v_allowed:=exists(select 1 from commercial.tenant_memberships m where m.tenant_id=v_session.tenant_id and m.user_id=auth.uid() and m.membership_status='active' and m.member_role in ('owner','admin'));
 if not v_allowed and not private.is_platform_admin() then raise exception 'company owner/admin approval required' using errcode='42501'; end if;
 update commercial.support_assist_sessions set status=case when p_approve then 'approved' else 'rejected' end,
  approved_by=case when p_approve then auth.uid() else null end,
  starts_at=case when p_approve then now() else null end,
  expires_at=case when p_approve then now()+interval '30 minutes' else null end,decided_at=now()
 where id=p_session_id;
 insert into commercial.support_case_audit(case_id,actor_user_id,action,after_data)
 values(v_case_id,auth.uid(),case when p_approve then 'assist_consent_approved' else 'assist_consent_rejected' end,
  jsonb_build_object('session_id',p_session_id,'expires_at',case when p_approve then now()+interval '30 minutes' else null end));
 perform private.queue_maaref_notification(v_session.requested_by,'commercial_support_assist_decision:'||p_session_id::text,'system',case when p_approve then 'تمت الموافقة على طلب المساعدة' else 'تم رفض طلب المساعدة' end,case when p_approve then 'وافق مسؤول الشركة على تسجيل موافقة جلسة المساعدة المحددة.' else 'رفض مسؤول الشركة طلب جلسة المساعدة.' end,'commercial-support.html',jsonb_build_object('case_id',v_case_id,'session_id',p_session_id));
end;
$$;

create or replace function public.commercial_owner_support_dashboard()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_result jsonb;
begin
 if not private.is_platform_admin() then raise exception 'platform owner permission required' using errcode='42501'; end if;
 select jsonb_build_object(
  'staff',coalesce((select jsonb_agg(jsonb_build_object('user_id',s.user_id,'support_level',s.support_level,'is_active',s.is_active,'scope_type',s.scope_type,'scope_id',s.scope_id,'capabilities',s.capabilities,'created_at',s.created_at) order by s.support_level,s.created_at) from commercial.support_staff s),'[]'::jsonb),
  'cases',coalesce((select jsonb_agg(jsonb_build_object('case_id',c.id,'target_type',c.target_type,'company_name',coalesce(t.display_name,r.legal_name),'subject',c.subject,'priority',c.priority,'status',c.status,'assigned_to',c.assigned_to,'sla_due_at',c.sla_due_at,'created_at',c.created_at) order by c.created_at desc) from commercial.support_cases c left join commercial.business_tenants t on t.id=c.tenant_id left join commercial.resellers r on r.id=c.reseller_id),'[]'::jsonb),
  'metrics',jsonb_build_object('open_cases',(select count(*) from commercial.support_cases c where c.status not in ('resolved','closed')),
   'critical_cases',(select count(*) from commercial.support_cases c where c.priority='critical' and c.status not in ('resolved','closed')),
   'overdue_cases',(select count(*) from commercial.support_cases c where c.sla_due_at<now() and c.status not in ('resolved','closed')))
 ) into v_result;
 return v_result;
end;
$$;

create or replace function public.commercial_owner_set_support_staff(
 p_user_id uuid,p_support_level smallint,p_is_active boolean,p_scope_type text,p_scope_id uuid,p_capabilities text[]
) returns void language plpgsql security definer set search_path=''
as $$
begin
 if not private.is_platform_admin() then raise exception 'platform owner permission required' using errcode='42501'; end if;
 if p_user_id is null or p_support_level not between 1 and 3 or p_is_active is null
  or p_scope_type not in ('all','tenant','reseller')
  or ((p_scope_type='all')<>(p_scope_id is null))
  or not (coalesce(p_capabilities,array[]::text[]) <@ array['view','reply','assign','internal_note','change_status','request_assist','manage_team']::text[])
 then raise exception 'invalid support staff configuration' using errcode='22023'; end if;
 if p_scope_type='tenant' and not exists(select 1 from commercial.business_tenants where id=p_scope_id) then raise exception 'tenant scope not found' using errcode='22023'; end if;
 if p_scope_type='reseller' and not exists(select 1 from commercial.resellers where id=p_scope_id) then raise exception 'reseller scope not found' using errcode='22023'; end if;
 insert into commercial.support_staff(user_id,support_level,is_active,scope_type,scope_id,capabilities,created_by)
 values(p_user_id,p_support_level,p_is_active,p_scope_type,p_scope_id,coalesce(p_capabilities,array['view','reply']::text[]),auth.uid())
 on conflict(user_id) do update set support_level=excluded.support_level,is_active=excluded.is_active,
  scope_type=excluded.scope_type,scope_id=excluded.scope_id,capabilities=excluded.capabilities,updated_at=now();
 insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
 values(auth.uid(),'commercial_support_staff_updated','support_staff',p_user_id,
  jsonb_build_object('support_level',p_support_level,'is_active',p_is_active,'scope_type',p_scope_type,'scope_id',p_scope_id,'capabilities',p_capabilities));
end;
$$;

revoke all on function public.commercial_support_create_case(text,uuid,text,text,text,text) from public,anon,authenticated;
revoke all on function public.commercial_support_my_cases() from public,anon,authenticated;
revoke all on function public.commercial_support_pending_assist() from public,anon,authenticated;
revoke all on function public.commercial_support_dashboard() from public,anon,authenticated;
revoke all on function public.commercial_support_case_thread(uuid) from public,anon,authenticated;
revoke all on function public.commercial_support_reply_case(uuid,text,boolean) from public,anon,authenticated;
revoke all on function public.commercial_support_assign_case(uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.commercial_support_set_case_status(uuid,text,text) from public,anon,authenticated;
revoke all on function public.commercial_support_request_assist(uuid,text) from public,anon,authenticated;
revoke all on function public.commercial_support_decide_assist(uuid,boolean) from public,anon,authenticated;
revoke all on function public.commercial_owner_support_dashboard() from public,anon,authenticated;
revoke all on function public.commercial_owner_set_support_staff(uuid,smallint,boolean,text,uuid,text[]) from public,anon,authenticated;

grant execute on function public.commercial_support_create_case(text,uuid,text,text,text,text) to authenticated;
grant execute on function public.commercial_support_my_cases() to authenticated;
grant execute on function public.commercial_support_pending_assist() to authenticated;
grant execute on function public.commercial_support_dashboard() to authenticated;
grant execute on function public.commercial_support_case_thread(uuid) to authenticated;
grant execute on function public.commercial_support_reply_case(uuid,text,boolean) to authenticated;
grant execute on function public.commercial_support_assign_case(uuid,uuid,text) to authenticated;
grant execute on function public.commercial_support_set_case_status(uuid,text,text) to authenticated;
grant execute on function public.commercial_support_request_assist(uuid,text) to authenticated;
grant execute on function public.commercial_support_decide_assist(uuid,boolean) to authenticated;
grant execute on function public.commercial_owner_support_dashboard() to authenticated;
grant execute on function public.commercial_owner_set_support_staff(uuid,smallint,boolean,text,uuid,text[]) to authenticated;

commit;
