-- Automatic courier reliability score for admin review. The score is informational and never triggers an automatic financial penalty.
create or replace function public.admin_get_courier_performance_score(p_user_id uuid,p_courier_type text,p_organization_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare
 v_completed integer:=0;v_declined integer:=0;v_active integer:=0;v_finalized integer:=0;
 v_avg_rating numeric:=0;v_rating_count integer:=0;v_penalty numeric:=0;v_issues integer:=0;
 v_late integer:=0;v_rejected integer:=0;v_completion numeric:=0;v_score numeric;v_label text;
begin
 if auth.uid() is null or not private.is_platform_admin() then raise exception 'صلاحية إدارة المنصة مطلوبة' using errcode='42501'; end if;
 if p_user_id is null or p_courier_type not in ('company','free') then raise exception 'بيانات المندوب غير صحيحة'; end if;
 if p_courier_type='company' then
  select count(*) filter(where status='delivered'),count(*) filter(where status in ('rejected','expired')),
   count(*) filter(where status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))
  into v_completed,v_declined,v_active from public.delivery_courier_assignments
  where courier_user_id=p_user_id and (p_organization_id is null or provider_organization_id=p_organization_id);
 else
  select count(*) filter(where status='delivered'),count(*) filter(where status in ('rejected','expired')),
   count(*) filter(where status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer'))
  into v_completed,v_declined,v_active from public.platform_delivery_assignments where courier_user_id=p_user_id;
 end if;
 v_finalized:=v_completed+v_declined;
 if v_finalized>0 then v_completion:=round((v_completed::numeric/v_finalized)*100,1); end if;
 select coalesce(avg(r.rating),0),count(*) into v_avg_rating,v_rating_count from public.courier_delivery_ratings r where r.ratee_user_id=p_user_id;
 select coalesce(sum(greatest(0,-e.impact)),0),count(*),count(*) filter(where e.event_type='late_pickup'),
  count(*) filter(where e.event_type in ('rejected','no_response'))
 into v_penalty,v_issues,v_late,v_rejected from public.courier_reliability_events e
 where e.courier_user_id=p_user_id
  and ((p_courier_type='free' and e.organization_id is null) or (p_courier_type='company' and (p_organization_id is null or e.organization_id=p_organization_id)))
  and e.status='recorded';
 if v_finalized>=5 and v_rating_count>=3 then
  v_score:=round(greatest(0,least(100,(0.70*v_completion)+(0.30*v_avg_rating*20)-least(25,v_penalty))),1);
  v_label:=case when v_score>=90 then 'ممتاز' when v_score>=75 then 'جيد' when v_score>=60 then 'يحتاج تحسين' else 'تحت المراجعة' end;
 else v_label:='بيانات غير كافية'; end if;
 return jsonb_build_object('score',v_score,'label',v_label,'completion_rate',v_completion,'completed_tasks',v_completed,
  'declined_tasks',v_declined,'active_tasks',v_active,'finalized_tasks',v_finalized,'average_rating',round(v_avg_rating,2),
  'rating_count',v_rating_count,'confirmed_issues',v_issues,'late_pickups',v_late,'rejected_or_no_response',v_rejected,'reliability_penalty',v_penalty);
end;
$$;
revoke all on function public.admin_get_courier_performance_score(uuid,text,uuid) from public,anon;
grant execute on function public.admin_get_courier_performance_score(uuid,text,uuid) to authenticated;
notify pgrst,'reload schema';
