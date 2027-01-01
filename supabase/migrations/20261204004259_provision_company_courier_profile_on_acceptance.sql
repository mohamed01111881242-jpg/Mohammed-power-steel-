
create or replace function public.review_delivery_company_application(p_application_id uuid,p_decision text,p_company_note text default null)
returns jsonb language plpgsql security definer set search_path='' as $function$
declare v_app public.delivery_company_applications%rowtype; v_org public.organizations%rowtype; v_actor uuid:=(select auth.uid());
begin
 select * into v_app from public.delivery_company_applications where id=p_application_id for update;
 if v_actor is null or v_app.id is null or not private.has_org_role(v_app.organization_id,array['owner','admin','manager']) then
  raise exception 'Delivery company manager access required' using errcode='42501';
 end if;
 if p_decision not in ('accepted','rejected','waitlisted') then raise exception 'Invalid application decision'; end if;
 if v_app.status not in ('pending','waitlisted') then raise exception 'This application has already been processed'; end if;
 select * into v_org from public.organizations where id=v_app.organization_id;
 if p_decision='accepted' then
  insert into public.memberships(organization_id,user_id,member_role)
  values(v_app.organization_id,v_app.courier_user_id,'staff')
  on conflict(organization_id,user_id) do nothing;
  insert into public.delivery_courier_presence(organization_id,user_id,is_available)
  values(v_app.organization_id,v_app.courier_user_id,false)
  on conflict(organization_id,user_id) do nothing;
  insert into public.delivery_courier_profiles(
   organization_id,courier_user_id,display_name,phone,vehicle_type,service_areas,company_notes,company_status
  ) values(
   v_app.organization_id,v_app.courier_user_id,
   coalesce(nullif(trim(v_app.applicant_name),''),'مندوب'),
   coalesce(nullif(trim(v_app.applicant_phone),''),''),
   coalesce(nullif(trim(v_app.vehicle_type),''),''),
   coalesce(v_app.service_areas,'{}'::text[]),
   left(coalesce(nullif(trim(p_company_note),''),nullif(trim(v_app.company_note),''),''),1000),
   'active'
  )
  on conflict(organization_id,courier_user_id) do update set
   display_name=case when nullif(trim(excluded.display_name),'') is not null and excluded.display_name<>'مندوب' then excluded.display_name else public.delivery_courier_profiles.display_name end,
   phone=case when nullif(trim(excluded.phone),'') is not null then excluded.phone else public.delivery_courier_profiles.phone end,
   vehicle_type=case when nullif(trim(excluded.vehicle_type),'') is not null then excluded.vehicle_type else public.delivery_courier_profiles.vehicle_type end,
   service_areas=case when cardinality(excluded.service_areas)>0 then excluded.service_areas else public.delivery_courier_profiles.service_areas end,
   company_notes=case when nullif(trim(excluded.company_notes),'') is not null then excluded.company_notes else public.delivery_courier_profiles.company_notes end,
   company_status='active',updated_at=now();
 end if;
 update public.delivery_company_applications set status=p_decision,
  company_note=left(nullif(trim(p_company_note),''),1200),reviewed_by=v_actor,reviewed_at=now(),updated_at=now()
 where id=p_application_id;
 insert into public.delivery_company_application_events(application_id,actor_user_id,from_status,to_status,note)
 values(p_application_id,v_actor,v_app.status,p_decision,left(nullif(trim(p_company_note),''),1200));
 insert into public.maaref_notifications(user_id,event_key,category,title,body,target_path,payload)
 values(v_app.courier_user_id,'delivery_application_decision:'||v_app.id::text,'delivery',
  case p_decision when 'accepted' then 'تم قبول طلب انضمامك' when 'waitlisted' then 'تم وضعك في قائمة الانتظار' else 'تم رفض طلب انضمامك' end,
  case p_decision when 'accepted' then 'وافقت شركة '||v_org.name||' على انضمامك. تم تجهيز ملف المندوب ويمكنك الآن فتح بوابة المندوب.' when 'waitlisted' then 'وضعت شركة '||v_org.name||' طلبك في قائمة الانتظار.' else 'راجِع ملاحظة الشركة لمعرفة سبب القرار.' end,
  'courier.html',jsonb_build_object('organization_id',v_app.organization_id,'application_id',v_app.id,'status',p_decision,'company_note',nullif(trim(p_company_note),'')));
 return jsonb_build_object('success',true,'application_id',p_application_id,'status',p_decision,'organization_id',v_app.organization_id);
end;
$function$;

insert into public.delivery_courier_profiles(organization_id,courier_user_id,display_name,phone,vehicle_type,service_areas,company_notes,company_status)
select a.organization_id,a.courier_user_id,
 coalesce(nullif(trim(a.applicant_name),''),'مندوب'),
 coalesce(nullif(trim(a.applicant_phone),''),''),
 coalesce(nullif(trim(a.vehicle_type),''),''),
 coalesce(a.service_areas,'{}'::text[]),
 left(coalesce(nullif(trim(a.company_note),''),''),1000),
 'active'
from public.delivery_company_applications a
join public.memberships m on m.organization_id=a.organization_id and m.user_id=a.courier_user_id and m.member_role='staff'
where a.status='accepted'
on conflict(organization_id,courier_user_id) do nothing;

revoke all on function public.review_delivery_company_application(uuid,text,text) from public,anon;
grant execute on function public.review_delivery_company_application(uuid,text,text) to authenticated;
