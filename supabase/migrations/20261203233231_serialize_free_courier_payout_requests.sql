
create or replace function public.request_platform_courier_payout(p_amount_egp numeric,p_note text default '')
returns uuid language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid:=(select auth.uid());v_wallet jsonb;v_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='42501'; end if;
 perform 1 from public.platform_courier_profiles p where p.user_id=v_user and p.approval_status='approved' for update;
 if not found then raise exception 'حساب المندوب الحر غير معتمد'; end if;
 if p_amount_egp is null or p_amount_egp<=0 then raise exception 'أدخل مبلغ سحب صحيح'; end if;
 v_wallet:=public.get_my_platform_courier_wallet_summary();
 if p_amount_egp>(v_wallet->>'available_balance')::numeric then raise exception 'الرصيد المتاح لا يكفي لهذا السحب'; end if;
 insert into public.platform_courier_payout_requests(courier_user_id,amount_egp,note)
 values(v_user,p_amount_egp,left(coalesce(p_note,''),300)) returning id into v_id;
 perform private.queue_maaref_notification(v_user,'platform-courier-payout-request:'||v_id::text,'finance',
  'تم استلام طلب سحبك','تم إرسال طلب السحب إلى إدارة معارف للمراجعة.','courier.html',
  jsonb_build_object('payout_request_id',v_id,'amount_egp',p_amount_egp));
 return v_id;
end;
$fn$;
revoke all on function public.request_platform_courier_payout(numeric,text) from public,anon;
grant execute on function public.request_platform_courier_payout(numeric,text) to authenticated;
