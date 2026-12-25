
create or replace function public.create_support_case(
 p_sector text,p_category text,p_subject text,p_message text,
 p_related_entity_type text default null,p_related_entity_id uuid default null,p_priority text default 'normal'
) returns uuid language plpgsql security definer set search_path=''
as $$
declare v_case_id uuid;v_agent uuid;v_department text;v_related_type text;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='42501';end if;
 if p_sector not in ('customer','restaurant','courier','bus','professional','workshop','company','factory','supplier','contractor','delivery_company','platform') then raise exception 'Invalid support sector';end if;
 if char_length(trim(coalesce(p_subject,''))) not between 4 and 160 then raise exception 'Subject must be 4 to 160 characters';end if;
 if char_length(trim(coalesce(p_message,''))) not between 1 and 4000 then raise exception 'Message must be 1 to 4000 characters';end if;
 if coalesce(p_priority,'normal') not in ('low','normal','high','urgent') then raise exception 'Invalid priority';end if;
 v_related_type:=nullif(trim(coalesce(p_related_entity_type,'')),'');
 if (v_related_type is null) <> (p_related_entity_id is null) then raise exception 'Related order type and ID must be supplied together';end if;
 if v_related_type='service_request' then
  if not exists(
   select 1 from public.service_requests sr
   where sr.id=p_related_entity_id
    and (sr.created_by=auth.uid() or exists(select 1 from public.memberships m where m.organization_id=sr.organization_id and m.user_id=auth.uid()))
  ) then raise exception 'You are not allowed to attach this service request' using errcode='42501';end if;
 elsif v_related_type='bus_booking' then
  if not exists(
   select 1 from public.bus_bookings b
   where b.id=p_related_entity_id
    and (b.customer_id=auth.uid() or exists(select 1 from public.bus_trips t where t.id=b.trip_id and t.driver_id=auth.uid()))
  ) then raise exception 'You are not allowed to attach this bus booking' using errcode='42501';end if;
 elsif v_related_type is not null then
  raise exception 'Unsupported related order type';
 end if;
 v_department:=case when p_sector='restaurant' then 'restaurants' when p_sector in ('courier','delivery_company') then 'delivery' when p_sector='bus' then 'transport' else 'marketplace' end;
 insert into public.support_cases(requester_user_id,sector,category,subject,related_entity_type,related_entity_id,priority,department,sla_due_at)
 values(auth.uid(),p_sector,left(trim(coalesce(p_category,'general')),80),trim(p_subject),v_related_type,p_related_entity_id,coalesce(p_priority,'normal'),
 v_department,now()+case coalesce(p_priority,'normal') when 'urgent' then interval '5 minutes' when 'high' then interval '15 minutes' when 'low' then interval '60 minutes' else interval '30 minutes' end)
 returning id into v_case_id;
 select s.user_id into v_agent from public.platform_admin_staff s
 where s.is_active and 'support.read'=any(s.permissions)
 and (s.support_departments @> array['all']::text[] or s.support_departments @> array[v_department]::text[] or s.support_departments @> array['general']::text[])
 order by (select count(*) from public.support_cases c where c.assigned_to=s.user_id and c.status not in ('resolved','closed')) asc,s.updated_at asc,s.user_id
 for update of s skip locked limit 1;
 if v_agent is null then
  select a.user_id into v_agent from public.platform_admins a join auth.users u on u.id=a.user_id
  where lower(u.email)='mohamed01111881242@gmail.com'
  order by (select count(*) from public.support_cases c where c.assigned_to=a.user_id and c.status not in ('resolved','closed')) asc,a.granted_at asc,a.user_id
  for update of a skip locked limit 1;
 end if;
 if v_agent is not null then
  update public.support_cases set assigned_to=v_agent,assigned_at=now(),status='assigned' where id=v_case_id;
  insert into public.support_case_assignment_history(case_id,from_user_id,to_user_id,actor_user_id,action,reason)
  values(v_case_id,null,v_agent,auth.uid(),'reassigned','توزيع تلقائي حسب أقل عدد من التذاكر المفتوحة والقسم المختص');
 end if;
 insert into public.support_case_messages(case_id,sender_user_id,sender_role,body)
 values(v_case_id,auth.uid(),'requester',trim(p_message));
 if v_agent is not null then
  perform private.queue_maaref_notification(v_agent,'support_case_assigned:'||v_case_id::text,'system','تذكرة دعم جديدة تم إسنادها إليك',
   'تم إسناد تذكرة دعم جديدة: '||left(trim(p_subject),160),'support.html',jsonb_build_object('case_id',v_case_id,'sector',p_sector,'related_entity_type',v_related_type,'related_entity_id',p_related_entity_id));
 end if;
 return v_case_id;
end $$;
