-- MAAREF COURIER SHIFT PUSH REMINDER SCHEDULER
-- REVIEWED AGAINST LIVE TABLE SHAPES ON 2026-12-09.
-- IMPORTANT: DO NOT APPLY TO PRODUCTION until migration-history/schema reconciliation is complete.
-- This is a branch-side SQL implementation draft. It uses the existing notification tables
-- and next_attempt_at so the existing dispatcher can pick up jobs at their due time.

create or replace function private.cancel_courier_shift_reminders(
  p_assignment_id uuid,
  p_work_date date default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_count integer := 0;
begin
  update public.maaref_notification_jobs j
     set status = 'skipped',
         last_error = 'Courier shift reminder cancelled: attendance recorded or assignment changed'
    from public.maaref_notifications n
   where n.id = j.notification_id
     and n.payload ->> 'assignment_id' = p_assignment_id::text
     and n.event_key like 'courier-shift:%'
     and (p_work_date is null or n.payload ->> 'work_date' = p_work_date::text)
     and j.status = 'pending';
  get diagnostics v_count = row_count;
  return v_count;
end;
$function$;

create or replace function private.schedule_courier_shift_reminders(
  p_horizon_days integer default 7
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_today date := (now() at time zone 'Africa/Cairo')::date;
  v_assignment record;
  v_day date;
  v_start_time time;
  v_shift_start timestamptz;
  v_fire_at timestamptz;
  v_stage record;
  v_notification_id uuid;
  v_recipient_id uuid;
  v_created integer := 0;
  v_cancelled integer := 0;
  v_days integer := greatest(1, least(coalesce(p_horizon_days, 7), 14));
  v_start_key text;
begin
  -- Attendance already recorded means no reminder/escalation should remain for that shift.
  for v_assignment in
    select a.id, a.user_id, a.courier_source, a.organization_id,
           a.start_time, a.active_from, a.active_until
      from public.courier_start_assignments a
     where a.is_active
       and a.active_until >= v_today
       and a.active_from <= v_today + v_days
  loop
    for v_day in
      select g::date
        from generate_series(
          greatest(v_assignment.active_from, v_today)::timestamp,
          least(v_assignment.active_until, v_today + v_days)::timestamp,
          interval '1 day'
        ) g
    loop
      if exists (
        select 1 from public.courier_start_attendance atn
         where atn.assignment_id = v_assignment.id
           and atn.work_date = v_day
      ) then
        v_cancelled := v_cancelled + private.cancel_courier_shift_reminders(v_assignment.id, v_day);
        continue;
      end if;

      v_start_time := private.courier_shift_start_time(
        v_assignment.user_id,
        v_assignment.courier_source,
        v_assignment.organization_id,
        v_day,
        v_assignment.start_time
      );
      if v_start_time is null then
        v_cancelled := v_cancelled + private.cancel_courier_shift_reminders(v_assignment.id, v_day);
        continue;
      end if;

      v_shift_start := (
        (v_day::text || ' ' || v_start_time::text)::timestamp
        at time zone 'Africa/Cairo'
      );
      v_start_key := to_char(v_shift_start at time zone 'Africa/Cairo', 'YYYYMMDDHH24MI');

      for v_stage in
        select * from (values
          ('t30', -30, 'باقي 30 دقيقة على ورديتك', 'وردية معارف ستبدأ بعد 30 دقيقة. جهّز نفسك وتأكد من الوصول لنقطة بدء العمل.'),
          ('t10', -10, 'باقي 10 دقائق على ورديتك', 'وردية معارف ستبدأ بعد 10 دقائق. افتح التطبيق واستعد لتسجيل الحضور بالموقع.'),
          ('start', 0, 'موعد بداية الوردية الآن', 'بدأ موعد ورديتك. توجّه إلى نقطة البداية وسجّل حضورك من التطبيق.'),
          ('late5', 5, 'تأخر تسجيل حضور الوردية', 'مرّت 5 دقائق على موعد بداية الوردية ولم يُسجل حضورك. سجّل حضورك أو أبلغ المشرف بسبب التأخير.'),
          ('late15', 15, 'تنبيه تأخير الوردية', 'مرّت 15 دقيقة على موعد بداية الوردية دون تسجيل حضور. يرجى التواصل مع المشرف فورًا.')
        ) as s(stage_key, offset_minutes, title, body)
      loop
        v_fire_at := v_shift_start + make_interval(mins => v_stage.offset_minutes);
        -- Do not send stale reminders if the scheduler was offline for more than one minute.
        if v_fire_at < now() - interval '1 minute'
           or v_fire_at > now() + make_interval(days => v_days) then
          continue;
        end if;

        v_notification_id := null;
        insert into public.maaref_notifications(
          user_id, event_key, category, title, body, target_path, payload
        ) values (
          v_assignment.user_id,
          'courier-shift:' || v_assignment.id::text || ':' || v_day::text || ':' || v_start_key || ':' || v_stage.stage_key,
          'delivery',
          v_stage.title,
          v_stage.body,
          '/courier.html#attendance',
          jsonb_build_object(
            'type', 'courier_shift_reminder',
            'assignment_id', v_assignment.id,
            'work_date', v_day,
            'stage', v_stage.stage_key,
            'scheduled_at', v_fire_at,
            'shift_start_at', v_shift_start
          )
        )
        on conflict (user_id, event_key) do nothing
        returning id into v_notification_id;

        if v_notification_id is not null then
          insert into public.maaref_notification_jobs(
            notification_id, user_id, channel, status, next_attempt_at
          ) values
            (v_notification_id, v_assignment.user_id, 'push', 'pending', v_fire_at),
            (v_notification_id, v_assignment.user_id, 'whatsapp', 'pending', v_fire_at)
          on conflict (notification_id, channel) do nothing;
          v_created := v_created + 1;
        end if;

        -- Escalate only after the grace period; never notify arbitrary organization members.
        if v_stage.stage_key in ('late5', 'late15') then
          for v_recipient_id in
            select distinct m.user_id
              from public.memberships m
             where v_assignment.courier_source = 'company'
               and m.organization_id = v_assignment.organization_id
               and m.member_role in ('owner', 'admin', 'manager')
               and m.user_id <> v_assignment.user_id
            union
            select pa.user_id
              from public.platform_admins pa
             where v_assignment.courier_source = 'platform'
               and v_recipient_id is distinct from v_assignment.user_id
          loop
            -- The second UNION arm is intentionally limited to platform admins.
            if v_recipient_id is null or v_recipient_id = v_assignment.user_id then
              continue;
            end if;
            v_notification_id := null;
            insert into public.maaref_notifications(
              user_id, event_key, category, title, body, target_path, payload
            ) values (
              v_recipient_id,
              'courier-shift-escalation:' || v_assignment.id::text || ':' || v_day::text || ':' || v_start_key || ':' || v_stage.stage_key,
              'delivery',
              case when v_stage.stage_key = 'late5' then 'مندوب لم يسجل الحضور' else 'تصعيد تأخير مندوب — 15 دقيقة' end,
              'المندوب المعيّن لم يسجل الحضور حتى الآن. راجع لوحة متابعة المندوبين واتخذ الإجراء المناسب.',
              '/bus-admin.html#courier-operations',
              jsonb_build_object(
                'type', 'courier_shift_escalation',
                'assignment_id', v_assignment.id,
                'courier_user_id', v_assignment.user_id,
                'work_date', v_day,
                'stage', v_stage.stage_key,
                'scheduled_at', v_fire_at
              )
            )
            on conflict (user_id, event_key) do nothing
            returning id into v_notification_id;

            if v_notification_id is not null then
              insert into public.maaref_notification_jobs(
                notification_id, user_id, channel, status, next_attempt_at
              ) values
                (v_notification_id, v_recipient_id, 'push', 'pending', v_fire_at),
                (v_notification_id, v_recipient_id, 'whatsapp', 'pending', v_fire_at)
              on conflict (notification_id, channel) do nothing;
              v_created := v_created + 1;
            end if;
          end loop;
        end if;
      end loop;
    end loop;
  end loop;

  return jsonb_build_object(
    'created_notifications', v_created,
    'cancelled_jobs', v_cancelled,
    'horizon_days', v_days,
    'evaluated_at', now()
  );
end;
$function$;

create or replace function private.cancel_courier_shift_reminders_on_attendance()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  perform private.cancel_courier_shift_reminders(new.assignment_id, new.work_date);
  return new;
end;
$function$;

create or replace function private.cancel_courier_shift_reminders_on_assignment_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'DELETE' then
    perform private.cancel_courier_shift_reminders(old.id, null);
    return old;
  end if;
  if old.is_active is distinct from new.is_active
     or old.active_from is distinct from new.active_from
     or old.active_until is distinct from new.active_until
     or old.start_time is distinct from new.start_time then
    perform private.cancel_courier_shift_reminders(old.id, null);
  end if;
  return new;
end;
$function$;

drop trigger if exists courier_shift_reminders_cancel_after_attendance on public.courier_start_attendance;
create trigger courier_shift_reminders_cancel_after_attendance
after insert on public.courier_start_attendance
for each row execute function private.cancel_courier_shift_reminders_on_attendance();

drop trigger if exists courier_shift_reminders_cancel_after_assignment_change on public.courier_start_assignments;
create trigger courier_shift_reminders_cancel_after_assignment_change
after update of is_active, active_from, active_until, start_time or delete
on public.courier_start_assignments
for each row execute function private.cancel_courier_shift_reminders_on_assignment_change();

revoke all on function private.schedule_courier_shift_reminders(integer) from public, anon, authenticated;
revoke all on function private.cancel_courier_shift_reminders(uuid, date) from public, anon, authenticated;
revoke all on function private.cancel_courier_shift_reminders_on_attendance() from public, anon, authenticated;
revoke all on function private.cancel_courier_shift_reminders_on_assignment_change() from public, anon, authenticated;
grant execute on function private.schedule_courier_shift_reminders(integer) to postgres;

-- After this SQL has passed staging tests, add a dedicated minute cron job:
-- select cron.schedule(
--   'maaref-courier-shift-reminder-scheduler',
--   '* * * * *',
--   $$select private.schedule_courier_shift_reminders(7);$$
-- );
-- Keep the existing notification dispatcher cron separate. It must be repaired and tested
-- against the actual production maaref_notification_jobs schema before relying on delivery.
