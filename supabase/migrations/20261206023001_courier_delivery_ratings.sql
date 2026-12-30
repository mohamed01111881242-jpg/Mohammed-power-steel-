-- Mutual ratings for completed courier deliveries.
create table if not exists public.courier_delivery_ratings (
 id uuid primary key default gen_random_uuid(),
 delivery_request_id uuid not null references public.service_requests(id) on delete cascade,
 assignment_source text not null check(assignment_source in ('company','platform')),
 assignment_id uuid not null,
 rater_user_id uuid not null references auth.users(id) on delete cascade,
 ratee_user_id uuid not null references auth.users(id) on delete cascade,
 rater_role text not null check(rater_role in ('customer','courier')),
 rating smallint not null check(rating between 1 and 5),
 comment text not null default '',
 created_at timestamptz not null default now(),
 unique(assignment_source,assignment_id,rater_user_id)
);
create index if not exists courier_delivery_ratings_ratee_idx on public.courier_delivery_ratings(ratee_user_id,rater_role,created_at desc);
alter table public.courier_delivery_ratings enable row level security;
revoke all on public.courier_delivery_ratings from anon,authenticated;
grant select on public.courier_delivery_ratings to authenticated;
do $policy$
begin
 if not exists (
  select 1 from pg_policies
  where schemaname='public' and tablename='courier_delivery_ratings'
   and policyname='courier_ratings_customer_self_read'
 ) then
  create policy courier_ratings_customer_self_read
   on public.courier_delivery_ratings for select to authenticated
   using (ratee_user_id=(select auth.uid()) and rater_role='customer');
 end if;
end;
$policy$;

create or replace function public.submit_courier_delivery_rating(
 p_assignment_id uuid,p_source text,p_rating smallint,p_comment text default ''
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare v_request uuid;v_courier uuid;v_status text;v_customer uuid;v_ratee uuid;v_role text;v_rating_id uuid;
begin
 if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
 if p_rating not between 1 and 5 then raise exception 'التقييم يجب أن يكون من نجمة إلى 5 نجوم'; end if;
 if p_source='company' then
  select delivery_request_id,courier_user_id,status into v_request,v_courier,v_status
  from public.delivery_courier_assignments where id=p_assignment_id;
 elsif p_source='platform' then
  select delivery_request_id,courier_user_id,status into v_request,v_courier,v_status
  from public.platform_delivery_assignments where id=p_assignment_id;
 else raise exception 'مصدر المهمة غير صالح'; end if;
 if v_status is distinct from 'delivered' then raise exception 'يمكن التقييم بعد اكتمال التسليم فقط'; end if;
 select created_by into v_customer from public.service_requests where id=v_request and request_type='delivery';
 if v_customer is null then raise exception 'العميل المرتبط بالطلب غير موجود'; end if;
 if auth.uid()=v_customer then v_ratee:=v_courier;v_role:='customer';
 elsif auth.uid()=v_courier then v_ratee:=v_customer;v_role:='courier';
 else raise exception 'لا تملك صلاحية تقييم أطراف هذا الطلب' using errcode='42501'; end if;
 insert into public.courier_delivery_ratings(delivery_request_id,assignment_source,assignment_id,rater_user_id,ratee_user_id,rater_role,rating,comment)
 values(v_request,p_source,p_assignment_id,auth.uid(),v_ratee,v_role,p_rating,left(trim(coalesce(p_comment,'')),1000))
 on conflict(assignment_source,assignment_id,rater_user_id)
 do update set rating=excluded.rating,comment=excluded.comment,created_at=now()
 returning id into v_rating_id;
 perform private.queue_maaref_notification(v_ratee,'courier_delivery_rating:'||v_rating_id::text,'courier_rating',
  'تقييم جديد بعد طلب توصيل','تم استلام تقييم جديد بعد اكتمال طلب توصيل.',
  case when v_role='customer' then 'courier.html' else 'customer.html' end,
  jsonb_build_object('rating_id',v_rating_id,'rating',p_rating,'rater_role',v_role));
 return jsonb_build_object('rating_id',v_rating_id,'rater_role',v_role,'rating',p_rating);
end;
$$;

create or replace function public.get_my_courier_rating_summary()
returns jsonb
language sql stable set search_path=''
as $summary$
 select jsonb_build_object(
  'average_rating',coalesce(round(avg(r.rating)::numeric,2),0),
  'rating_count',count(r.id),
  'recent',coalesce(jsonb_agg(jsonb_build_object('rating',r.rating,'comment',r.comment,'created_at',r.created_at) order by r.created_at desc) filter(where r.id is not null),'[]'::jsonb)
 )
 from public.courier_delivery_ratings r
 where r.ratee_user_id=(select auth.uid()) and r.rater_role='customer';
$summary$;
revoke all on function public.submit_courier_delivery_rating(uuid,text,smallint,text) from public,anon;
revoke all on function public.get_my_courier_rating_summary() from public,anon;
grant execute on function public.submit_courier_delivery_rating(uuid,text,smallint,text) to authenticated;
grant execute on function public.get_my_courier_rating_summary() to authenticated;
