-- Prevent approved one-off courier shifts from overlapping for the same courier.
-- Advisory locks serialize approvals across concurrent admin requests.
begin;

create or replace function public.admin_review_courier_shift_request(
 p_request_id uuid,p_decision text,p_note text default ''
)
returns boolean
language plpgsql
security definer
set search_path=''
as $$
declare
 v_request public.courier_shift_requests%rowtype;
 v_conflict uuid;
 v_working_user uuid;
 v_participants uuid[];
 v_locked_user uuid;
begin
 if auth.uid() is null or not private.is_platform_admin() then
  raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501';
 end if;
 if p_decision not in ('approved','rejected') then
  raise exception 'قرار الوردية غير صالح' using errcode='22023';
 end if;

 select * into v_request
 from public.courier_shift_requests
 where id=p_request_id and status='pending_admin'
 for update;
 if v_request.id is null then
  raise exception 'طلب الوردية غير موجود أو لم يكتمل مسار الموافقة' using errcode='55000';
 end if;

 if p_decision='approved' then
  v_working_user:=case when v_request.request_type='swap_shift'
    then v_request.counterpart_user_id else v_request.requester_user_id end;
  if v_working_user is null then
   raise exception 'المندوب المكلف بالوردية غير محدد' using errcode='22023';
  end if;
  v_participants:=case when v_request.request_type='swap_shift'
    then array[v_request.requester_user_id,v_request.counterpart_user_id]
    else array[v_request.requester_user_id] end;

  -- Lock every participant in deterministic order to prevent approval races.
  for v_locked_user in
   select distinct x.user_id
   from unnest(v_participants) as x(user_id)
   where x.user_id is not null
   order by x.user_id
  loop
   perform pg_advisory_xact_lock(hashtextextended(v_locked_user::text,0));
  end loop;

  select s.id into v_conflict
  from public.courier_shift_requests s
  where s.id<>p_request_id
   and s.status='approved'
   and s.starts_at<v_request.ends_at
   and s.ends_at>v_request.starts_at
   and (
    s.requester_user_id=any(v_participants)
    or s.counterpart_user_id=any(v_participants)
   )
  order by s.starts_at
  limit 1;
  if v_conflict is not null then
   raise exception 'لا يمكن اعتماد الوردية: يوجد طلب وردية معتمد متداخل للمندوب نفسه'
    using errcode='23P01',detail='conflicting_shift_request_id='||v_conflict::text;
  end if;

  -- A courier cannot be assigned a new/borrowed shift while approved leave
  -- covers that period. Company and Maaref-free leave records stay separate.
  if v_request.courier_source='platform' then
   if exists(
    select 1 from public.platform_courier_leave_requests l
    where l.courier_user_id=v_working_user and l.status='approved'
     and l.starts_at<v_request.ends_at and l.ends_at>v_request.starts_at
   ) then
    raise exception 'لا يمكن اعتماد الوردية: المندوب لديه إجازة معتمدة في نفس الفترة'
     using errcode='23P01';
   end if;
  else
   if exists(
    select 1 from public.courier_leave_requests l
    where l.organization_id=v_request.organization_id
     and l.courier_user_id=v_working_user
     and l.status in ('approved','active')
     and l.starts_at<v_request.ends_at and l.ends_at>v_request.starts_at
   ) then
    raise exception 'لا يمكن اعتماد الوردية: المندوب لديه إجازة معتمدة في نفس الفترة'
     using errcode='23P01';
   end if;
  end if;
 end if;

 update public.courier_shift_requests
 set status=p_decision,
  reviewed_by=auth.uid(),
  reviewed_at=now(),
  review_note=left(trim(coalesce(p_note,'')),1000),
  updated_at=now()
 where id=p_request_id;

 begin
  perform private.queue_maaref_notification(
   v_request.requester_user_id,
   'courier_shift_decision:'||p_request_id::text,
   'courier_shift',
   case when p_decision='approved' then 'تمت الموافقة على طلب الوردية' else 'تم رفض طلب الوردية' end,
   coalesce(nullif(trim(p_note),''),'تم تحديث حالة طلب الوردية.'),
   'courier.html',
   jsonb_build_object('shift_request_id',p_request_id,'status',p_decision)
  );
 exception when others then
  raise warning 'Courier shift decision saved but requester notification failed: %',sqlerrm;
 end;
 if v_request.counterpart_user_id is not null then
  begin
   perform private.queue_maaref_notification(
    v_request.counterpart_user_id,
    'courier_shift_decision_other:'||p_request_id::text,
    'courier_shift',
    'تحديث طلب تبديل الوردية',
    'تم تحديث حالة طلب تبديل الوردية.',
    'courier.html',
    jsonb_build_object('shift_request_id',p_request_id,'status',p_decision)
   );
  exception when others then
   raise warning 'Courier shift decision saved but counterpart notification failed: %',sqlerrm;
  end;
 end if;
 return true;
end;
$$;

revoke all on function public.admin_review_courier_shift_request(uuid,text,text) from public,anon;
grant execute on function public.admin_review_courier_shift_request(uuid,text,text) to authenticated;

commit;
