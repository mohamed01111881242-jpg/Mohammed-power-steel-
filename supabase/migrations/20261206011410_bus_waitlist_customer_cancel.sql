create or replace function public.bus_cancel_waitlist(p_waitlist_id uuid) returns boolean
language plpgsql security definer set search_path='' as $$
declare v_uid uuid:=(select auth.uid());
begin
 if v_uid is null then raise exception 'سجل الدخول أولاً'; end if;
 update public.bus_waitlist set status='cancelled',updated_at=now()
 where id=p_waitlist_id and customer_id=v_uid and status='waiting';
 if not found then raise exception 'طلب الانتظار غير موجود أو تم تحويله لحجز'; end if;
 return true;
end; $$;
revoke all on function public.bus_cancel_waitlist(uuid) from public,anon;
grant execute on function public.bus_cancel_waitlist(uuid) to authenticated;