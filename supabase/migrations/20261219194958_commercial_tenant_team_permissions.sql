-- Tenant team management with platform-owner delegation.
-- Feature branch only; tenant member management is denied until owner grants tenant.manage_members.
begin;

create or replace function public.commercial_tenant_my_companies()
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
   'tenant_id',t.id,'display_name',t.display_name,'tenant_status',t.status,
   'source_type',t.source_type,'member_role',m.member_role
 ) order by t.created_at desc),'[]'::jsonb)
 into v_result
 from commercial.tenant_memberships m
 join commercial.business_tenants t on t.id=m.tenant_id
 where m.user_id=auth.uid() and m.membership_status='active';
 return v_result;
end;
$$;

create or replace function public.commercial_tenant_team_dashboard(p_tenant_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_result jsonb; v_role text;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select m.member_role into v_role
 from commercial.tenant_memberships m
 join commercial.business_tenants t on t.id=m.tenant_id
 where m.tenant_id=p_tenant_id and m.user_id=auth.uid()
   and m.membership_status='active' and t.status='active'
 for share of m;
 if v_role is null or v_role not in ('owner','admin')
    or not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_members') then
   raise exception 'tenant member-management permission required' using errcode='42501';
 end if;
 select jsonb_build_object(
   'tenant_id',t.id,'display_name',t.display_name,'source_type',t.source_type,
   'members',coalesce((
     select jsonb_agg(jsonb_build_object(
       'id',m.id,'user_id',m.user_id,'email',u.email,'member_role',m.member_role,
       'membership_status',m.membership_status,'invited_at',m.created_at,
       'activated_at',m.activated_at
     ) order by case m.member_role when 'owner' then 0 when 'admin' then 1 else 2 end,m.created_at)
     from commercial.tenant_memberships m join auth.users u on u.id=m.user_id
     where m.tenant_id=t.id
   ),'[]'::jsonb)
 ) into v_result
 from commercial.business_tenants t where t.id=p_tenant_id;
 return v_result;
end;
$$;

create or replace function public.commercial_tenant_invite_member(
 p_tenant_id uuid,p_email text,p_member_role text default 'member'
) returns uuid language plpgsql security definer set search_path = ''
as $$
declare v_actor_role text; v_user_id uuid; v_member_id uuid; v_email text:=lower(btrim(coalesce(p_email,'')));
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 if p_member_role not in ('admin','member') or v_email='' or position('@' in v_email)<2 then
   raise exception 'valid email and member role are required' using errcode='22023';
 end if;
 select m.member_role into v_actor_role
 from commercial.tenant_memberships m join commercial.business_tenants t on t.id=m.tenant_id
 where m.tenant_id=p_tenant_id and m.user_id=auth.uid()
   and m.membership_status='active' and t.status='active'
 for share of m;
 if v_actor_role is null or v_actor_role not in ('owner','admin')
    or not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_members') then
   raise exception 'tenant member-management permission required' using errcode='42501';
 end if;
 if v_actor_role='admin' and p_member_role<>'member' then
   raise exception 'company admins may invite members only; only the owner can appoint admins' using errcode='42501';
 end if;
 select u.id into v_user_id from auth.users u where lower(u.email)=v_email order by u.created_at desc limit 1;
 if v_user_id is null then raise exception 'this email must register a Maaref account before invitation' using errcode='22023'; end if;
 if v_actor_role='admin' and exists(select 1 from commercial.tenant_memberships x where x.tenant_id=p_tenant_id and x.user_id=v_user_id and x.member_role<>'member') then
   raise exception 'company admins cannot modify existing admin memberships' using errcode='42501';
 end if;
 insert into commercial.tenant_memberships as existing_membership(tenant_id,user_id,member_role,membership_status,invited_by,activated_at)
 values(p_tenant_id,v_user_id,p_member_role,'invited',auth.uid(),null)
 on conflict(tenant_id,user_id) do update set
   member_role=excluded.member_role,membership_status='invited',
   invited_by=auth.uid(),activated_at=null,updated_at=now()
 where existing_membership.membership_status in ('revoked','suspended','invited')
   and existing_membership.member_role<>'owner'
 returning id into v_member_id;
 if v_member_id is null then raise exception 'this user already has an active company membership' using errcode='22023'; end if;
 insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
 values(auth.uid(),'tenant_member_invited','tenant_memberships',v_member_id,
   jsonb_build_object('tenant_id',p_tenant_id,'invitee_user_id',v_user_id,'role',p_member_role));
 return v_member_id;
end;
$$;

create or replace function public.commercial_tenant_accept_member_invitation(p_tenant_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare v_member_id uuid;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 if not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_members') then
   raise exception 'company member invitations are currently disabled by the platform owner' using errcode='42501';
 end if;
 update commercial.tenant_memberships m
 set membership_status='active',activated_at=now(),updated_at=now()
 from commercial.business_tenants t
 where m.tenant_id=p_tenant_id and m.tenant_id=t.id and m.user_id=auth.uid()
   and m.membership_status='invited' and t.status='active'
 returning m.id into v_member_id;
 if v_member_id is null then raise exception 'no valid invitation for this account and company' using errcode='42501'; end if;
 insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
 values(auth.uid(),'tenant_member_invitation_accepted','tenant_memberships',v_member_id,
   jsonb_build_object('tenant_id',p_tenant_id));
end;
$$;

create or replace function public.commercial_tenant_update_member(
 p_tenant_id uuid,p_member_id uuid,p_member_role text,p_membership_status text
) returns void language plpgsql security definer set search_path = ''
as $$
declare v_actor_role text; v_target commercial.tenant_memberships%rowtype;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 if p_member_role not in ('admin','member') or p_membership_status not in ('active','suspended','revoked') then
   raise exception 'invalid member role or status' using errcode='22023';
 end if;
 select m.member_role into v_actor_role
 from commercial.tenant_memberships m join commercial.business_tenants t on t.id=m.tenant_id
 where m.tenant_id=p_tenant_id and m.user_id=auth.uid()
   and m.membership_status='active' and t.status='active'
 for share of m;
 if v_actor_role is null or v_actor_role not in ('owner','admin')
    or not private.commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_members') then
   raise exception 'tenant member-management permission required' using errcode='42501';
 end if;
 select * into v_target from commercial.tenant_memberships
 where id=p_member_id and tenant_id=p_tenant_id for update;
 if not found or v_target.member_role='owner' then
   raise exception 'member not found or owner membership is protected' using errcode='42501';
 end if;
 if v_actor_role='admin' and (v_target.member_role<>'member' or p_member_role<>'member') then
   raise exception 'company admins cannot change another admin or appoint admins' using errcode='42501';
 end if;
 update commercial.tenant_memberships
 set member_role=p_member_role,membership_status=p_membership_status,
     activated_at=case when p_membership_status='active' then coalesce(activated_at,now()) else activated_at end,
     updated_at=now()
 where id=p_member_id and tenant_id=p_tenant_id;
 insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
 values(auth.uid(),'tenant_member_updated','tenant_memberships',p_member_id,
   jsonb_build_object('tenant_id',p_tenant_id,'before_role',v_target.member_role,
     'before_status',v_target.membership_status,'after_role',p_member_role,'after_status',p_membership_status));
end;
$$;

revoke all on function public.commercial_tenant_my_companies() from public,anon,authenticated;
revoke all on function public.commercial_tenant_team_dashboard(uuid) from public,anon,authenticated;
revoke all on function public.commercial_tenant_invite_member(uuid,text,text) from public,anon,authenticated;
revoke all on function public.commercial_tenant_accept_member_invitation(uuid) from public,anon,authenticated;
revoke all on function public.commercial_tenant_update_member(uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.commercial_tenant_my_companies() to authenticated;
grant execute on function public.commercial_tenant_team_dashboard(uuid) to authenticated;
grant execute on function public.commercial_tenant_invite_member(uuid,text,text) to authenticated;
grant execute on function public.commercial_tenant_accept_member_invitation(uuid) to authenticated;
grant execute on function public.commercial_tenant_update_member(uuid,uuid,text,text) to authenticated;

commit;
