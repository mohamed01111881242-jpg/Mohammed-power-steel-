
alter table public.offers
  add column if not exists accepted_at timestamptz;

update public.offers
set accepted_at = coalesce(accepted_at, updated_at, created_at)
where status = 'accepted' and accepted_at is null;

create or replace function public.respond_to_offer(p_offer_id uuid, p_decision text)
returns void
language plpgsql
set search_path = ''
as $function$
declare
  v_request_id uuid;
  v_request_org_id uuid;
  v_request_status text;
begin
  if (select auth.uid()) is null then raise exception 'Sign in is required'; end if;
  if p_decision not in ('accepted','rejected') then raise exception 'Invalid offer decision'; end if;

  select o.request_id into v_request_id
  from public.offers o where o.id = p_offer_id;
  if v_request_id is null then raise exception 'Offer not found'; end if;

  select r.organization_id,r.status into v_request_org_id,v_request_status
  from public.service_requests r where r.id = v_request_id for update;
  if v_request_org_id is null then raise exception 'Request not found'; end if;
  if not private.has_org_role(v_request_org_id,array['owner','admin','manager']) then
    raise exception 'Only the request owner team can decide on offers'; 
  end if;
  if v_request_status <> 'open' then raise exception 'This request is no longer open'; end if;

  update public.offers
  set status=p_decision,
      accepted_at=case when p_decision='accepted' then now() else null end,
      updated_at=now()
  where id=p_offer_id and status='submitted';
  if not found then raise exception 'This offer has already been processed'; end if;

  if p_decision='accepted' then
    update public.service_requests set status='in_progress',updated_at=now()
    where id=v_request_id and status='open';
    update public.offers set status='rejected',updated_at=now()
    where request_id=v_request_id and id<>p_offer_id and status='submitted';
  end if;
end;
$function$;

create or replace function private.enforce_delivery_schedule_eligibility()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_city text;
  v_restaurant uuid;
  v_restaurant_type text;
  v_covered boolean := false;
begin
  if new.status<>'offered' then return new; end if;

  if not public.is_organization_open_now(new.provider_organization_id) then
    raise exception 'Delivery company is outside its operating hours';
  end if;
  if not public.is_courier_scheduled_now(new.provider_organization_id,new.courier_user_id) then
    raise exception 'Courier is outside the saved work shift';
  end if;
  if exists(
    select 1 from public.courier_leave_requests l
    where l.organization_id=new.provider_organization_id
      and l.courier_user_id=new.courier_user_id
      and l.status in ('approved','active')
      and l.starts_at<=now() and l.ends_at>now()
  ) then
    raise exception 'Courier has an approved leave or active pause';
  end if;
  if not exists(
    select 1 from public.delivery_courier_presence p
    where p.organization_id=new.provider_organization_id
      and p.user_id=new.courier_user_id
      and p.is_available=true
      and p.last_seen_at>now()-interval '3 minutes'
  ) then
    raise exception 'Courier is not currently available';
  end if;

  select r.city,r.organization_id into v_city,v_restaurant
  from public.service_requests r where r.id=new.delivery_request_id;

  select exists(
    select 1 from public.delivery_coverage_areas a
    where a.organization_id=new.provider_organization_id and a.is_active
      and (
        private.normalize_maaref_city(a.city)=private.normalize_maaref_city(v_city)
        or private.normalize_maaref_city(a.city) like '%'||private.normalize_maaref_city(v_city)||'%'
        or private.normalize_maaref_city(v_city) like '%'||private.normalize_maaref_city(a.city)||'%'
      )
  ) or exists(
    select 1 from public.organizations o
    where o.id=new.provider_organization_id
      and (
        private.normalize_maaref_city(o.city)=private.normalize_maaref_city(v_city)
        or exists(
          select 1 from unnest(coalesce(o.service_areas,'{}'::text[])) a
          where length(trim(a))>=2 and (
            private.normalize_maaref_city(a)=private.normalize_maaref_city(v_city)
            or private.normalize_maaref_city(a) like '%'||private.normalize_maaref_city(v_city)||'%'
            or private.normalize_maaref_city(v_city) like '%'||private.normalize_maaref_city(a)||'%'
          )
        )
      )
  ) into v_covered;

  if not coalesce(v_covered,false) then
    raise exception 'Delivery company does not cover this city';
  end if;

  select o.account_type into v_restaurant_type
  from public.organizations o where o.id=v_restaurant;
  if v_restaurant_type='restaurant' and not public.is_restaurant_open_now(v_restaurant) then
    raise exception 'Restaurant is outside its delivery operating hours';
  end if;

  insert into public.courier_compensation_contracts(
    organization_id,courier_user_id,pay_model,courier_share_percent,
    company_commission_percent,platform_fee_percent,base_salary_egp,approved_by
  )
  select new.provider_organization_id,new.courier_user_id,'commission',85,10,5,0,(select auth.uid())
  where not exists(
    select 1 from public.courier_compensation_contracts c
    where c.organization_id=new.provider_organization_id
      and c.courier_user_id=new.courier_user_id
      and c.is_active and c.effective_from<=now()
      and (c.effective_until is null or c.effective_until>now())
  )
  on conflict(organization_id,courier_user_id)
    where is_active=true and effective_until is null do nothing;

  return new;
end;
$function$;

create or replace function public.process_expired_delivery_dispatches()
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_item record;
  v_count integer := 0;
  v_alt record;
  v_assignment_id uuid;
  v_attempt_no integer;
  v_pickup_lat double precision;
  v_pickup_lng double precision;
  v_target record;
begin
  perform set_config('request.jwt.claim.role','service_role',true);

  -- Existing 45-second courier response cycle.
  for v_item in
    select a.delivery_request_id
    from public.delivery_courier_assignments a
    join public.delivery_dispatch_attempts d on d.assignment_id=a.id
    where a.status='offered' and d.outcome='offered' and d.expires_at<=now()
    order by d.expires_at
    limit 100
  loop
    perform public.advance_delivery_courier(v_item.delivery_request_id);
    v_count:=v_count+1;
  end loop;

  -- 30 minutes after the customer accepts a company's offer:
  -- transfer directly to another covered company with an available courier.
  for v_item in
    select r.id as request_id,r.created_by as customer_user_id,r.title,r.city,
           o.id as old_offer_id,o.provider_organization_id as old_company_id,
           o.price,o.details
    from public.service_requests r
    join public.offers o on o.request_id=r.id and o.status='accepted'
    where r.request_type='delivery'
      and r.status='in_progress'
      and coalesce(o.accepted_at,o.updated_at) <= now()-interval '30 minutes'
      and not exists(
        select 1 from public.delivery_courier_assignments a
        where a.delivery_request_id=r.id
          and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')
      )
    order by coalesce(o.accepted_at,o.updated_at)
    limit 100
    for update of r,o skip locked
  loop
    select org.id as organization_id,org.created_by as company_owner_id,
           m.user_id as courier_user_id
    into v_alt
    from public.organizations org
    join public.memberships m on m.organization_id=org.id
    join public.delivery_courier_presence p
      on p.organization_id=org.id and p.user_id=m.user_id
    left join public.delivery_request_pickup_locations loc
      on loc.delivery_request_id=v_item.request_id
    where org.account_type='delivery_company'
      and org.is_listed=true
      and org.created_by is not null
      and org.id<>v_item.old_company_id
      and public.is_organization_open_now(org.id)
      and p.is_available=true
      and p.last_seen_at>now()-interval '3 minutes'
      and public.is_courier_scheduled_now(org.id,m.user_id)
      and not exists(
        select 1 from public.courier_leave_requests l
        where l.organization_id=org.id and l.courier_user_id=m.user_id
          and l.status in ('approved','active')
          and l.starts_at<=now() and l.ends_at>now()
      )
      and (
        exists(
          select 1 from public.delivery_coverage_areas a
          where a.organization_id=org.id and a.is_active
            and (
              private.normalize_maaref_city(a.city)=private.normalize_maaref_city(v_item.city)
              or private.normalize_maaref_city(a.city) like '%'||private.normalize_maaref_city(v_item.city)||'%'
              or private.normalize_maaref_city(v_item.city) like '%'||private.normalize_maaref_city(a.city)||'%'
            )
        )
        or private.normalize_maaref_city(org.city)=private.normalize_maaref_city(v_item.city)
        or exists(
          select 1 from unnest(coalesce(org.service_areas,'{}'::text[])) a
          where length(trim(a))>=2 and (
            private.normalize_maaref_city(a)=private.normalize_maaref_city(v_item.city)
            or private.normalize_maaref_city(a) like '%'||private.normalize_maaref_city(v_item.city)||'%'
            or private.normalize_maaref_city(v_item.city) like '%'||private.normalize_maaref_city(a)||'%'
          )
        )
      )
      and not exists(
        select 1 from public.offers prior
        where prior.request_id=v_item.request_id
          and prior.provider_organization_id=org.id
          and prior.status='rejected'
      )
      and not exists(
        select 1 from public.delivery_dispatch_attempts tried
        where tried.delivery_request_id=v_item.request_id
          and tried.courier_user_id=m.user_id
      )
      and (
        select count(*) from public.delivery_courier_assignments active
        where active.courier_user_id=m.user_id
          and active.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')
      )<2
    order by
      case when loc.pickup_latitude is not null and p.current_latitude is not null
        then (p.current_latitude-loc.pickup_latitude)^2+(p.current_longitude-loc.pickup_longitude)^2
        else 999999 end,
      (select count(*) from public.delivery_courier_assignments active
       where active.courier_user_id=m.user_id
         and active.status in ('accepted','heading_to_pickup','picked_up','heading_to_customer')),
      p.last_seen_at desc
    limit 1;

    if v_alt.organization_id is not null then
      update public.offers
      set status='withdrawn',updated_at=now()
      where id=v_item.old_offer_id and status='accepted';

      insert into public.offers(
        request_id,provider_organization_id,created_by,price,details,status,accepted_at
      ) values(
        v_item.request_id,v_alt.organization_id,v_alt.company_owner_id,
        v_item.price,coalesce(v_item.details,'تم نقل طلب التوصيل تلقائيًا بعد انتهاء مهلة الشركة السابقة.'),
        'accepted',now()
      )
      on conflict(request_id,provider_organization_id) do update
      set price=excluded.price,
          details=excluded.details,
          status='accepted',
          accepted_at=now(),
          updated_at=now();

      select a.id into v_assignment_id
      from public.delivery_courier_assignments a
      where a.delivery_request_id=v_item.request_id
      for update;

      if v_assignment_id is null then
        insert into public.delivery_courier_assignments(
          delivery_request_id,provider_organization_id,courier_user_id,assigned_by,status,offered_at,updated_at
        ) values(
          v_item.request_id,v_alt.organization_id,v_alt.courier_user_id,
          v_alt.company_owner_id,'offered',now(),now()
        )
        returning id into v_assignment_id;
      else
        update public.delivery_courier_assignments
        set provider_organization_id=v_alt.organization_id,
            courier_user_id=v_alt.courier_user_id,
            assigned_by=v_alt.company_owner_id,
            status='offered',offered_at=now(),responded_at=null,
            picked_up_at=null,delivered_at=null,updated_at=now()
        where id=v_assignment_id;
      end if;

      select coalesce(max(d.attempt_number),0)+1 into v_attempt_no
      from public.delivery_dispatch_attempts d
      where d.delivery_request_id=v_item.request_id;

      insert into public.delivery_dispatch_attempts(
        delivery_request_id,assignment_id,provider_organization_id,courier_user_id,attempt_number
      ) values(
        v_item.request_id,v_assignment_id,v_alt.organization_id,v_alt.courier_user_id,v_attempt_no
      );

      insert into public.delivery_assignment_events(
        assignment_id,actor_user_id,event_type,event_details
      ) values(
        v_assignment_id,v_alt.company_owner_id,'automatic_company_reassignment',
        jsonb_build_object('from_company_id',v_item.old_company_id,
          'to_company_id',v_alt.organization_id,'courier_user_id',v_alt.courier_user_id,
          'company_timeout_minutes',30,'courier_response_seconds',45)
      );

      perform private.queue_maaref_notification(
        v_item.customer_user_id,
        'delivery-company-reassigned:'||v_item.request_id::text||':'||v_alt.organization_id::text,
        'delivery','تم نقل طلب التوصيل إلى شركة أخرى',
        'انتهت مهلة الشركة السابقة دون تعيين مندوب. تم تحويل الطلب تلقائيًا إلى شركة أخرى وإرساله إلى مندوب متاح.',
        'customer.html',
        jsonb_build_object('request_id',v_item.request_id,'company_id',v_alt.organization_id,'assignment_id',v_assignment_id)
      );

      for v_target in
        select distinct m.user_id
        from public.memberships m
        where m.organization_id=v_alt.organization_id
      loop
        perform private.queue_maaref_notification(
          v_target.user_id,
          'delivery-company-auto-assigned:'||v_item.request_id::text||':'||v_alt.organization_id::text,
          'delivery','تم تحويل طلب توصيل إلى شركتك',
          left(coalesce(v_item.title,'طلب توصيل')||' · تم إسناده تلقائيًا إلى مندوب متاح، ومهلة رد المندوب 45 ثانية.',220),
          'provider.html',
          jsonb_build_object('request_id',v_item.request_id,'assignment_id',v_assignment_id,'courier_user_id',v_alt.courier_user_id)
        );
      end loop;

      -- If the existing assignment row was reused, the INSERT notification trigger did not run.
      if exists(
        select 1 from public.delivery_assignment_events e
        where e.assignment_id=v_assignment_id
          and e.event_type='automatic_company_reassignment'
      ) then
        perform private.queue_maaref_notification(
          v_alt.courier_user_id,
          'courier-company-reassignment:'||v_assignment_id::text||':'||v_attempt_no::text,
          'delivery','لديك مهمة توصيل محوّلة تلقائيًا',
          left(coalesce(v_item.title,'طلب توصيل')||' · أمامك 45 ثانية للقبول أو الاعتذار.',220),
          'courier.html',
          jsonb_build_object('request_id',v_item.request_id,'assignment_id',v_assignment_id,'attempt_number',v_attempt_no)
        );
      end if;
    else
      -- No alternative courier is online: release the old company and reopen the request
      -- so other covered companies can submit offers. The original 90-minute deadline remains.
      update public.offers
      set status='withdrawn',updated_at=now()
      where id=v_item.old_offer_id and status='accepted';

      update public.service_requests
      set status='open',updated_at=now()
      where id=v_item.request_id and status='in_progress';

      perform private.queue_maaref_notification(
        v_item.customer_user_id,
        'delivery-company-timeout:'||v_item.request_id::text,
        'delivery','تم إعادة فتح طلب التوصيل',
        'لم تعيّن الشركة مندوبًا خلال 30 دقيقة، ولا يوجد حاليًا مندوب متاح لدى شركة بديلة. أُعيد عرض الطلب على الشركات الأخرى مع الاحتفاظ بموعد الإلغاء الأصلي.',
        'customer.html',
        jsonb_build_object('request_id',v_item.request_id,'company_timeout_minutes',30)
      );

      for v_target in
        select distinct o.id as organization_id,m.user_id
        from public.organizations o
        join public.memberships m on m.organization_id=o.id
        where o.account_type='delivery_company'
          and o.is_listed=true
          and o.id<>v_item.old_company_id
          and (
            private.normalize_maaref_city(o.city)=private.normalize_maaref_city(v_item.city)
            or exists(
              select 1 from unnest(coalesce(o.service_areas,'{}'::text[])) a
              where length(trim(a))>=2 and (
                private.normalize_maaref_city(a)=private.normalize_maaref_city(v_item.city)
                or private.normalize_maaref_city(a) like '%'||private.normalize_maaref_city(v_item.city)||'%'
                or private.normalize_maaref_city(v_item.city) like '%'||private.normalize_maaref_city(a)||'%'
              )
            )
            or exists(
              select 1 from public.delivery_coverage_areas a
              where a.organization_id=o.id and a.is_active
                and (
                  private.normalize_maaref_city(a.city)=private.normalize_maaref_city(v_item.city)
                  or private.normalize_maaref_city(a.city) like '%'||private.normalize_maaref_city(v_item.city)||'%'
                  or private.normalize_maaref_city(v_item.city) like '%'||private.normalize_maaref_city(a.city)||'%'
                )
            )
          )
          and not exists(
            select 1 from public.offers prior
            where prior.request_id=v_item.request_id
              and prior.provider_organization_id=o.id
              and prior.status='rejected'
          )
      loop
        perform private.queue_maaref_notification(
          v_target.user_id,
          'delivery-request-reopened:'||v_item.request_id::text||':'||v_target.organization_id::text,
          'delivery','طلب توصيل عاد إلى قائمة الطلبات',
          left(coalesce(v_item.title,'طلب توصيل')||' · الشركة السابقة لم تعيّن مندوبًا خلال 30 دقيقة.',220),
          'provider.html#requests',
          jsonb_build_object('request_id',v_item.request_id,'city',v_item.city)
        );
      end loop;
    end if;
    v_count:=v_count+1;
  end loop;

  -- 90-minute customer deadline: cancel only requests with no accepted company offer.
  for v_item in
    select r.id as request_id,r.created_by as customer_user_id,r.title
    from public.service_requests r
    where r.request_type='delivery'
      and r.status='open'
      and r.created_at<=now()-interval '90 minutes'
      and not exists(
        select 1 from public.offers o
        where o.request_id=r.id and o.status='accepted'
      )
      and not exists(
        select 1 from public.delivery_courier_assignments a
        where a.delivery_request_id=r.id
          and a.status in ('offered','accepted','heading_to_pickup','picked_up','heading_to_customer','delivered')
      )
    order by r.created_at
    limit 100
    for update of r skip locked
  loop
    update public.service_requests
    set status='cancelled',updated_at=now()
    where id=v_item.request_id and status='open';

    update public.offers
    set status='withdrawn',updated_at=now()
    where request_id=v_item.request_id and status='submitted';

    perform private.queue_maaref_notification(
      v_item.customer_user_id,
      'delivery-request-auto-cancelled:'||v_item.request_id::text,
      'delivery','تم إلغاء طلب التوصيل تلقائيًا',
      'لم تقبل أي شركة توصيل الطلب خلال 90 دقيقة من إنشائه، لذلك ألغاه النظام تلقائيًا.',
      'customer.html',
      jsonb_build_object('request_id',v_item.request_id,'cancelled_after_minutes',90)
    );
    v_count:=v_count+1;
  end loop;

  return v_count;
end;
$function$;
