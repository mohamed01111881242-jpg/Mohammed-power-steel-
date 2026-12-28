-- Send one in-app/push notification to each platform owner and delivery-authorized staff member
-- when an attendance alert crosses the 15-minute escalation threshold.
create or replace function public.process_courier_supervisor_attendance_escalations(
  p_now timestamptz default now()
)
returns integer
language plpgsql
security definer
set search_path=''
as $$
declare
  r record;
  v_admin uuid;
  v_count integer:=0;
begin
  for r in
    with escalated as (
      update public.courier_supervisor_attendance_alert_log l
         set admin_escalated_at=coalesce(l.admin_escalated_at,coalesce(p_now,now()))
       where l.acknowledged_at is null
         and l.admin_escalated_at is null
         and l.created_at <= coalesce(p_now,now()) - interval '15 minutes'
      returning l.id,l.group_id,l.courier_user_id,l.supervisor_user_id,
                l.work_date,l.alert_type,l.created_at,l.admin_escalated_at
    )
    select e.*,g.name as group_name,
      coalesce(nullif(trim(c.raw_user_meta_data->>'display_name'),''),nullif(trim(c.raw_user_meta_data->>'full_name'),''),nullif(trim(c.raw_user_meta_data->>'name'),''),'مندوب '||right(e.courier_user_id::text,6)) as courier_name,
      coalesce(nullif(trim(s.raw_user_meta_data->>'display_name'),''),nullif(trim(s.raw_user_meta_data->>'full_name'),''),nullif(trim(s.raw_user_meta_data->>'name'),''),'مشرف '||right(e.supervisor_user_id::text,6)) as supervisor_name
    from escalated e
    join public.courier_zone_groups g on g.id=e.group_id
    left join auth.users c on c.id=e.courier_user_id
    left join auth.users s on s.id=e.supervisor_user_id
  loop
    -- Immutable recipient scope: platform owners plus active staff with delivery read/manage.
    for v_admin in
      select a.user_id from public.platform_admins a
      union
      select st.user_id
        from public.platform_admin_staff st
       where st.is_active
         and (st.permissions @> array['delivery.read']::text[]
           or st.permissions @> array['delivery.manage']::text[])
    loop
      perform private.queue_maaref_notification(
        v_admin,
        'courier_attendance_admin_escalation:'||r.id::text||':'||v_admin::text,
        'delivery',
        'تصعيد تنبيه حضور مندوب',
        r.courier_name||' — مجموعة '||r.group_name||' — المشرف: '||r.supervisor_name||
          '. لم يؤكد المشرف التنبيه خلال 15 دقيقة. يرجى مراجعة لوحة متابعة المندوبين.',
        'admin.html#couriers',
        jsonb_build_object(
          'alert_id',r.id,'group_id',r.group_id,'courier_user_id',r.courier_user_id,
          'supervisor_user_id',r.supervisor_user_id,'work_date',r.work_date,
          'alert_type',r.alert_type,'escalated_at',r.admin_escalated_at
        )
      );
    end loop;
    v_count:=v_count+1;
  end loop;
  return v_count;
end;
$$;

revoke all on function public.process_courier_supervisor_attendance_escalations(timestamptz) from public,anon,authenticated;
comment on function public.process_courier_supervisor_attendance_escalations(timestamptz) is
  'Escalates unacknowledged supervisor attendance alerts after 15 minutes and queues deduplicated notifications for platform owners and active delivery-authorized platform staff.';
notify pgrst,'reload schema';
