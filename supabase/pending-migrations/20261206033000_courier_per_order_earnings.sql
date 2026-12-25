-- Per-delivery courier earnings and deductions, based on posted wallet ledger entries.
create or replace function public.get_my_courier_earnings_by_order(p_organization_id uuid default null)
returns jsonb
language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();v_result jsonb;
begin
 if v_user is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_organization_id is not null then
  if not private.is_org_member(p_organization_id) then raise exception 'عضوية شركة التوصيل مطلوبة' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
   'delivery_request_id',q.delivery_request_id,'title',q.title,'city',q.city,
   'earned',q.earned,'deductions',q.deductions,'net',q.earned-q.deductions,'pending',q.pending,'last_entry_at',q.last_entry_at
  ) order by q.last_entry_at desc),'[]'::jsonb) into v_result
  from (
   select l.delivery_request_id,coalesce(r.title,'طلب توصيل') title,r.city,
    coalesce(sum(case when l.status='posted' and l.amount_egp>0 then l.amount_egp else 0 end),0) earned,
    coalesce(sum(case when l.status='posted' and l.amount_egp<0 then abs(l.amount_egp) else 0 end),0) deductions,
    coalesce(sum(case when l.status='pending_review' then l.amount_egp else 0 end),0) pending,
    max(l.created_at) last_entry_at
   from public.courier_wallet_ledger l left join public.service_requests r on r.id=l.delivery_request_id
   where l.organization_id=p_organization_id and l.courier_user_id=v_user and l.delivery_request_id is not null
   group by l.delivery_request_id,r.title,r.city
  ) q;
 else
  if not exists(select 1 from public.platform_courier_profiles p where p.user_id=v_user) then
   raise exception 'ملف المندوب الحر غير موجود' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
   'delivery_request_id',q.delivery_request_id,'title',q.title,'city',q.city,
   'earned',q.earned,'deductions',q.deductions,'net',q.earned-q.deductions,'pending',q.pending,'last_entry_at',q.last_entry_at
  ) order by q.last_entry_at desc),'[]'::jsonb) into v_result
  from (
   select l.delivery_request_id,coalesce(r.title,'طلب توصيل') title,r.city,
    coalesce(sum(case when l.status in ('approved','paid') and l.entry_type in ('earning','bonus','adjustment') then l.amount_egp else 0 end),0) earned,
    coalesce(sum(case when l.status in ('approved','paid') and l.entry_type='deduction' then l.amount_egp else 0 end),0) deductions,
    coalesce(sum(case when l.status='pending' then l.amount_egp else 0 end),0) pending,
    max(l.created_at) last_entry_at
   from public.platform_courier_wallet_ledger l left join public.service_requests r on r.id=l.delivery_request_id
   where l.courier_user_id=v_user and l.delivery_request_id is not null
   group by l.delivery_request_id,r.title,r.city
  ) q;
 end if;
 return jsonb_build_object('orders',coalesce(v_result,'[]'::jsonb),'note','صافي الطلب محسوب من الحركات المعتمدة/المرحّلة فقط. الحركات المعلقة تظهر منفصلة ولا تدخل في صافي المستحق.');
end;
$$;
revoke all on function public.get_my_courier_earnings_by_order(uuid) from public,anon;
grant execute on function public.get_my_courier_earnings_by_order(uuid) to authenticated;
