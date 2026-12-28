-- Supervisor can read attendance only for groups explicitly assigned to them.
begin;
do $$
declare
  v_supervisor uuid:=gen_random_uuid();
  v_other_supervisor uuid:=gen_random_uuid();
  v_courier_a uuid:=gen_random_uuid();
  v_courier_b uuid:=gen_random_uuid();
  v_admin uuid:=gen_random_uuid();
  v_group_a uuid:=gen_random_uuid();
  v_group_b uuid:=gen_random_uuid();
  v_assignment_a uuid:=gen_random_uuid();
  v_assignment_b uuid:=gen_random_uuid();
  v_rows integer;
  v_label text;
  v_display text;
begin
  insert into auth.users(id) values(v_supervisor),(v_other_supervisor),(v_courier_a),(v_courier_b),(v_admin);
  update auth.users set raw_user_meta_data='{"display_name":"مندوب الاختبار أ"}'::jsonb where id=v_courier_a;
  update auth.users set raw_user_meta_data='{"full_name":"مندوب الاختبار ب"}'::jsonb where id=v_courier_b;
  insert into public.courier_zone_groups(id,name,courier_source,organization_id,created_by,supervisor_user_id,
    shift_start_place_label,shift_start_latitude,shift_start_longitude,shift_start_radius_m,shift_start_time)
  values
    (v_group_a,'مجموعة المشرف الأول','platform',null,v_admin,v_supervisor,'نقطة أ',30.0444,31.2357,150,'08:00'),
    (v_group_b,'مجموعة المشرف الثاني','platform',null,v_admin,v_other_supervisor,'نقطة ب',30.1,31.3,200,'09:00');
  insert into public.courier_zone_group_members(group_id,user_id)
  values(v_group_a,v_courier_a),(v_group_b,v_courier_b);
  insert into public.courier_start_assignments(id,user_id,courier_source,organization_id,place_label,latitude,longitude,
    radius_m,start_time,active_from,active_until,is_active,created_by)
  values
    (v_assignment_a,v_courier_a,'platform',null,'نقطة أ',30.0444,31.2357,150,'08:00',current_date,current_date,true,v_admin),
    (v_assignment_b,v_courier_b,'platform',null,'نقطة ب',30.1,31.3,200,'09:00',current_date,current_date,true,v_admin);
  insert into public.courier_start_attendance(assignment_id,user_id,work_date,latitude,longitude,distance_m,status)
  values(v_assignment_a,v_courier_a,current_date,30.0444,31.2357,12,'present'),
        (v_assignment_b,v_courier_b,current_date,30.1,31.3,25,'late');

  perform set_config('request.jwt.claim.sub',v_supervisor::text,true);
  select count(*) into v_rows from public.supervisor_list_my_courier_group_attendance(current_date);
  if v_rows<>1 then raise exception 'Supervisor must receive only the assigned group roster'; end if;
  if exists(select 1 from public.supervisor_list_my_courier_group_attendance(current_date)
    where group_id<>v_group_a or member_user_id<>v_courier_a) then
    raise exception 'Supervisor received another group or courier';
  end if;
  select shift_start_place_label,member_display_name into v_label,v_display
    from public.supervisor_list_my_courier_group_attendance(current_date);
  if v_label<>'نقطة أ' then raise exception 'Admin-defined group start point was not visible to its supervisor'; end if;
  if v_display<>'مندوب الاختبار أ' then raise exception 'Supervisor roster must show a safe courier display name'; end if;

  perform set_config('request.jwt.claim.sub',v_other_supervisor::text,true);
  select count(*) into v_rows from public.supervisor_list_my_courier_group_attendance(current_date);
  if v_rows<>1 or exists(select 1 from public.supervisor_list_my_courier_group_attendance(current_date)
    where group_id<>v_group_b or member_user_id<>v_courier_b) then
    raise exception 'Second supervisor scope was not isolated';
  end if;

  perform set_config('request.jwt.claim.sub',v_courier_a::text,true);
  select count(*) into v_rows from public.supervisor_list_my_courier_group_attendance(current_date);
  if v_rows<>0 then raise exception 'Courier without supervisor assignment must not see supervisor roster'; end if;

  perform set_config('request.jwt.claim.sub','',true);
  begin
    perform * from public.supervisor_list_my_courier_group_attendance(current_date);
    raise exception 'Anonymous call unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
end $$;
rollback;
