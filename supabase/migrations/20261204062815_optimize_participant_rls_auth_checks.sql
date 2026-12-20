-- Optimize participant RLS auth checks only when the corresponding tables
-- already exist at this point in migration replay. Some courier tables are
-- introduced by later migrations, so referencing them unconditionally here
-- breaks a clean replay from the documented legacy baseline.
do $migration$
begin
  if to_regclass('public.delivery_handoff_proofs') is not null then
    execute $policy$
      drop policy if exists delivery_handoff_proofs_participant_read on public.delivery_handoff_proofs;
      create policy delivery_handoff_proofs_participant_read on public.delivery_handoff_proofs
      for select to authenticated
      using (requester_user_id=(select auth.uid()) or courier_user_id=(select auth.uid()));
    $policy$;
  end if;

  if to_regclass('public.maaref_temp_courier_applications') is not null then
    execute $policy$
      drop policy if exists maaref_temp_application_participant_read on public.maaref_temp_courier_applications;
      create policy maaref_temp_application_participant_read on public.maaref_temp_courier_applications
      for select to authenticated
      using (
       courier_user_id=(select auth.uid()) or exists(
        select 1 from public.maaref_temp_courier_bookings b
        where b.id=maaref_temp_courier_applications.booking_id and (
         b.requester_user_id=(select auth.uid()) or exists(
          select 1 from public.memberships m
          where m.organization_id=b.requester_organization_id
           and m.user_id=(select auth.uid())
           and m.member_role in ('owner','admin','manager')
         )
        )
       )
      );
    $policy$;
  end if;

  if to_regclass('public.maaref_temp_courier_attendance') is not null
     and to_regclass('public.maaref_temp_courier_bookings') is not null then
    execute $policy$
      drop policy if exists maaref_temp_attendance_participant_read on public.maaref_temp_courier_attendance;
      create policy maaref_temp_attendance_participant_read on public.maaref_temp_courier_attendance
      for select to authenticated
      using (
       exists(select 1 from public.maaref_temp_courier_bookings b
        where b.id=maaref_temp_courier_attendance.booking_id and (
         b.requester_user_id=(select auth.uid()) or b.selected_courier_user_id=(select auth.uid()) or exists(
          select 1 from public.memberships m where m.organization_id=b.requester_organization_id
           and m.user_id=(select auth.uid()) and m.member_role in ('owner','admin','manager')
         )
        )
       )
      );
    $policy$;
  end if;

  if to_regclass('public.maaref_temp_courier_bookings') is not null then
    execute $policy$
      drop policy if exists maaref_temp_booking_participant_read on public.maaref_temp_courier_bookings;
      create policy maaref_temp_booking_participant_read on public.maaref_temp_courier_bookings
      for select to authenticated
      using (
       requester_user_id=(select auth.uid()) or selected_courier_user_id=(select auth.uid()) or exists(
        select 1 from public.memberships m where m.organization_id=maaref_temp_courier_bookings.requester_organization_id
         and m.user_id=(select auth.uid()) and m.member_role in ('owner','admin','manager')
       )
      );
    $policy$;
  end if;

  if to_regclass('public.maaref_temp_courier_events') is not null
     and to_regclass('public.maaref_temp_courier_bookings') is not null then
    execute $policy$
      drop policy if exists maaref_temp_event_participant_read on public.maaref_temp_courier_events;
      create policy maaref_temp_event_participant_read on public.maaref_temp_courier_events
      for select to authenticated
      using (
       actor_user_id=(select auth.uid()) or exists(
        select 1 from public.maaref_temp_courier_bookings b
        where b.id=maaref_temp_courier_events.booking_id and (
         b.requester_user_id=(select auth.uid()) or b.selected_courier_user_id=(select auth.uid()) or exists(
          select 1 from public.memberships m where m.organization_id=b.requester_organization_id
           and m.user_id=(select auth.uid()) and m.member_role in ('owner','admin','manager')
         )
        )
       )
      );
    $policy$;
  end if;
end
$migration$;
