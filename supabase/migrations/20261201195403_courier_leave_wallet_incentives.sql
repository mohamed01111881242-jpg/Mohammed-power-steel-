-- Courier leave, wallet ledger, payout requests, and incentive campaign foundations.
create table if not exists public.courier_leave_requests (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete cascade,
 courier_user_id uuid not null references auth.users(id) on delete cascade,
 request_type text not null check(request_type in ('planned_leave','emergency_leave','temporary_pause')),
 starts_at timestamptz not null,
 ends_at timestamptz not null,
 reason text,
 status text not null default 'pending'
  check(status in ('pending','approved','rejected','cancelled','active','completed','early_return_requested')),
 reviewer_user_id uuid references auth.users(id),
 review_reason text,
 reviewed_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(ends_at>starts_at)
);
create index if not exists courier_leave_org_dates_idx on public.courier_leave_requests(organization_id,starts_at,ends_at,status);
alter table public.courier_leave_requests enable row level security;
revoke all on public.courier_leave_requests from public,anon,authenticated;

create table if not exists public.courier_wallet_ledger (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete restrict,
 courier_user_id uuid not null references auth.users(id) on delete restrict,
 delivery_request_id uuid references public.service_requests(id) on delete restrict,
 entry_type text not null check(entry_type in ('earning','bonus','debt','deduction','payout','adjustment','reversal')),
 amount_egp numeric(12,2) not null check(amount_egp<>0),
 status text not null default 'pending_review' check(status in ('pending_review','posted','reversed','disputed')),
 description text not null,
 idempotency_key text,
 created_by uuid references auth.users(id),
 created_at timestamptz not null default now(),
 reviewed_by uuid references auth.users(id),
 reviewed_at timestamptz,
 reversal_of uuid references public.courier_wallet_ledger(id),
 unique(organization_id,idempotency_key)
);
create index if not exists courier_wallet_ledger_courier_idx
 on public.courier_wallet_ledger(organization_id,courier_user_id,created_at desc);
alter table public.courier_wallet_ledger enable row level security;
revoke all on public.courier_wallet_ledger from public,anon,authenticated;

create table if not exists public.courier_payout_requests (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete restrict,
 courier_user_id uuid not null references auth.users(id) on delete restrict,
 amount_egp numeric(12,2) not null check(amount_egp>0),
 status text not null default 'pending' check(status in ('pending','approved','rejected','paid')),
 payout_note text,
 reviewer_user_id uuid references auth.users(id),
 reviewed_at timestamptz,
 created_at timestamptz not null default now()
);
alter table public.courier_payout_requests enable row level security;
revoke all on public.courier_payout_requests from public,anon,authenticated;

create table if not exists public.courier_incentive_campaigns (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete cascade,
 name text not null check(length(trim(name)) between 2 and 140),
 description text not null default '',
 starts_at timestamptz not null,
 ends_at timestamptz not null,
 target_completed_deliveries integer not null check(target_completed_deliveries>0),
 reward_egp numeric(12,2) not null check(reward_egp>=0),
 minimum_rating numeric(3,2),
 is_active boolean not null default true,
 terms_snapshot jsonb not null default '{}'::jsonb,
 created_by uuid not null references auth.users(id),
 created_at timestamptz not null default now(),
 check(ends_at>starts_at)
);
create index if not exists courier_incentive_campaigns_org_idx
 on public.courier_incentive_campaigns(organization_id,starts_at,ends_at,is_active);
alter table public.courier_incentive_campaigns enable row level security;
revoke all on public.courier_incentive_campaigns from public,anon,authenticated;

create table if not exists public.courier_incentive_awards (
 id uuid primary key default gen_random_uuid(),
 campaign_id uuid not null references public.courier_incentive_campaigns(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 courier_user_id uuid not null references auth.users(id) on delete restrict,
 completed_deliveries integer not null default 0,
 reward_egp numeric(12,2) not null check(reward_egp>=0),
 status text not null default 'pending_review' check(status in ('pending_review','earned','paid','reversed')),
 created_at timestamptz not null default now(),
 unique(campaign_id,courier_user_id)
);
alter table public.courier_incentive_awards enable row level security;
revoke all on public.courier_incentive_awards from public,anon,authenticated;

create or replace function public.create_courier_leave_request(
 p_organization_id uuid,p_request_type text,p_starts_at timestamptz,p_ends_at timestamptz,p_reason text default null
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
 if (select auth.uid()) is null or not private.is_org_member(p_organization_id)
  or not exists(select 1 from public.organizations where id=p_organization_id and account_type='delivery_company') then
  raise exception 'Courier company membership required' using errcode='42501';
 end if;
 if p_request_type not in ('planned_leave','emergency_leave','temporary_pause')
  or p_starts_at is null or p_ends_at is null or p_ends_at<=p_starts_at then
  raise exception 'Invalid leave request details';
 end if;
 insert into public.courier_leave_requests(organization_id,courier_user_id,request_type,starts_at,ends_at,reason,status)
 values(p_organization_id,(select auth.uid()),p_request_type,p_starts_at,p_ends_at,
  nullif(trim(p_reason),''),case when p_request_type='temporary_pause' and p_starts_at<=now() then 'active' else 'pending' end)
 returning id into v_id;
 if p_request_type='temporary_pause' and p_starts_at<=now() then
  update public.delivery_courier_presence set is_available=false,updated_at=now()
   where organization_id=p_organization_id and user_id=(select auth.uid());
 end if;
 return v_id;
end;
$$;

create or replace function public.list_my_courier_leave_requests(p_organization_id uuid)
returns setof public.courier_leave_requests
language plpgsql stable security definer set search_path=''
as $$
begin
 if (select auth.uid()) is null or not private.is_org_member(p_organization_id) then
  raise exception 'Courier membership required' using errcode='42501';
 end if;
 return query select * from public.courier_leave_requests
 where organization_id=p_organization_id and courier_user_id=(select auth.uid())
 order by created_at desc limit 50;
end;
$$;

create or replace function public.list_company_courier_leave_requests(p_organization_id uuid)
returns setof public.courier_leave_requests
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 return query select * from public.courier_leave_requests
 where organization_id=p_organization_id order by created_at desc limit 200;
end;
$$;

create or replace function public.review_courier_leave_request(
 p_request_id uuid,p_decision text,p_reason text default null
)
returns void language plpgsql security definer set search_path=''
as $$
declare v_request public.courier_leave_requests%rowtype;
begin
 select * into v_request from public.courier_leave_requests where id=p_request_id for update;
 if v_request.id is null or not private.has_org_role(v_request.organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 if v_request.status not in ('pending','active') or p_decision not in ('approved','rejected') then
  raise exception 'Leave request cannot be reviewed in its current state';
 end if;
 update public.courier_leave_requests set status=p_decision,reviewer_user_id=(select auth.uid()),
  review_reason=nullif(trim(p_reason),''),reviewed_at=now(),updated_at=now()
 where id=p_request_id;
 if p_decision='approved' and v_request.starts_at<=now() then
  update public.delivery_courier_presence set is_available=false,updated_at=now()
   where organization_id=v_request.organization_id and user_id=v_request.courier_user_id;
 end if;
end;
$$;

create or replace function public.get_courier_wallet_summary(p_organization_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=(select auth.uid()); v_result jsonb;
begin
 if v_user is null or not private.is_org_member(p_organization_id) then
  raise exception 'Courier membership required' using errcode='42501';
 end if;
 select jsonb_build_object(
  'posted_credit',coalesce(sum(amount_egp) filter(where status='posted' and amount_egp>0),0),
  'posted_debit',coalesce(abs(sum(amount_egp) filter(where status='posted' and amount_egp<0)),0),
  'pending',coalesce(sum(amount_egp) filter(where status='pending_review'),0),
  'entries',coalesce(jsonb_agg(jsonb_build_object('entry_type',entry_type,'amount_egp',amount_egp,'status',status,'description',description,'created_at',created_at) order by created_at desc),'[]'::jsonb)
 ) into v_result from public.courier_wallet_ledger
 where organization_id=p_organization_id and courier_user_id=v_user;
 return coalesce(v_result,'{}'::jsonb);
end;
$$;

create or replace function public.request_courier_payout(
 p_organization_id uuid,p_amount_egp numeric,p_note text default null
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=(select auth.uid()); v_available numeric; v_id uuid;
begin
 if v_user is null or not private.is_org_member(p_organization_id) then
  raise exception 'Courier membership required' using errcode='42501';
 end if;
 perform 1 from public.memberships where organization_id=p_organization_id and user_id=v_user for update;
 if p_amount_egp is null or p_amount_egp<=0 then raise exception 'Enter a valid payout amount'; end if;
 select coalesce(sum(amount_egp),0) into v_available from public.courier_wallet_ledger
 where organization_id=p_organization_id and courier_user_id=v_user and status='posted';
 v_available:=v_available-coalesce((select sum(amount_egp) from public.courier_payout_requests
  where organization_id=p_organization_id and courier_user_id=v_user and status in ('pending','approved')),0);
 if p_amount_egp>v_available then raise exception 'Payout exceeds available balance'; end if;
 insert into public.courier_payout_requests(organization_id,courier_user_id,amount_egp,payout_note)
 values(p_organization_id,v_user,p_amount_egp,nullif(trim(p_note),'')) returning id into v_id;
 return v_id;
end;
$$;

create or replace function public.list_company_courier_payouts(p_organization_id uuid)
returns setof public.courier_payout_requests
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 return query select * from public.courier_payout_requests
 where organization_id=p_organization_id order by created_at desc limit 200;
end;
$$;

revoke all on function public.create_courier_leave_request(uuid,text,timestamptz,timestamptz,text) from public,anon;
revoke all on function public.list_my_courier_leave_requests(uuid) from public,anon;
revoke all on function public.list_company_courier_leave_requests(uuid) from public,anon;
revoke all on function public.review_courier_leave_request(uuid,text,text) from public,anon;
revoke all on function public.get_courier_wallet_summary(uuid) from public,anon;
revoke all on function public.request_courier_payout(uuid,numeric,text) from public,anon;
revoke all on function public.list_company_courier_payouts(uuid) from public,anon;
grant execute on function public.create_courier_leave_request(uuid,text,timestamptz,timestamptz,text) to authenticated;
grant execute on function public.list_my_courier_leave_requests(uuid) to authenticated;
grant execute on function public.list_company_courier_leave_requests(uuid) to authenticated;
grant execute on function public.review_courier_leave_request(uuid,text,text) to authenticated;
grant execute on function public.get_courier_wallet_summary(uuid) to authenticated;
grant execute on function public.request_courier_payout(uuid,numeric,text) to authenticated;
grant execute on function public.list_company_courier_payouts(uuid) to authenticated;

alter table public.courier_wallet_ledger
 add column if not exists payout_request_id uuid references public.courier_payout_requests(id) on delete restrict;
create unique index if not exists courier_wallet_payout_once_idx
 on public.courier_wallet_ledger(payout_request_id) where payout_request_id is not null;

create or replace function public.review_courier_payout_request(
 p_payout_request_id uuid,p_decision text,p_note text default null
)
returns void language plpgsql security definer set search_path=''
as $$
declare v_request public.courier_payout_requests%rowtype;
begin
 select * into v_request from public.courier_payout_requests
  where id=p_payout_request_id for update;
 if v_request.id is null or not private.has_org_role(v_request.organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 if p_decision not in ('approved','rejected','paid') then raise exception 'Invalid payout decision'; end if;
 if p_decision='paid' and v_request.status not in ('approved','paid') then
  raise exception 'Only an approved payout can be marked paid';
 end if;
 if p_decision in ('approved','rejected') and v_request.status<>'pending' then
  raise exception 'Only pending payout requests can be reviewed';
 end if;
 update public.courier_payout_requests set status=p_decision,
  reviewer_user_id=(select auth.uid()),reviewed_at=now(),
  payout_note=coalesce(nullif(trim(p_note),''),payout_note)
 where id=p_payout_request_id;
 if p_decision='paid' then
  insert into public.courier_wallet_ledger(
   organization_id,courier_user_id,entry_type,amount_egp,status,description,
   idempotency_key,created_by,reviewed_by,reviewed_at,payout_request_id
  ) values(
   v_request.organization_id,v_request.courier_user_id,'payout',-v_request.amount_egp,
   'posted','صرف مستحقات مندوب','payout:'||v_request.id::text,
   (select auth.uid()),(select auth.uid()),now(),v_request.id
  ) on conflict do nothing;
 end if;
end;
$$;
revoke all on function public.review_courier_payout_request(uuid,text,text) from public,anon;
grant execute on function public.review_courier_payout_request(uuid,text,text) to authenticated;

create or replace function public.create_courier_incentive_campaign(
 p_organization_id uuid,p_name text,p_description text,p_starts_at timestamptz,
 p_ends_at timestamptz,p_target_completed_deliveries integer,p_reward_egp numeric
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_id uuid;
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 if nullif(trim(p_name),'') is null or p_starts_at is null or p_ends_at<=p_starts_at
  or p_target_completed_deliveries<1 or p_reward_egp<=0 then
  raise exception 'Invalid incentive campaign details';
 end if;
 insert into public.courier_incentive_campaigns(
  organization_id,name,description,starts_at,ends_at,target_completed_deliveries,
  reward_egp,terms_snapshot,created_by
 ) values(
  p_organization_id,trim(p_name),coalesce(p_description,''),p_starts_at,p_ends_at,
  p_target_completed_deliveries,p_reward_egp,
  jsonb_build_object('target_completed_deliveries',p_target_completed_deliveries,'reward_egp',p_reward_egp),
  (select auth.uid())
 ) returning id into v_id;
 return v_id;
end;
$$;

create or replace function public.list_courier_incentive_campaigns(p_organization_id uuid)
returns setof public.courier_incentive_campaigns
language plpgsql stable security definer set search_path=''
as $$
begin
 if (select auth.uid()) is null or not private.is_org_member(p_organization_id) then
  raise exception 'Courier membership required' using errcode='42501';
 end if;
 return query select * from public.courier_incentive_campaigns
 where organization_id=p_organization_id and is_active=true order by starts_at desc limit 100;
end;
$$;

create or replace function private.award_completed_courier_campaigns()
returns trigger language plpgsql security definer set search_path=''
as $$
declare c record; v_award uuid;
begin
 if new.status='delivered' and old.status is distinct from new.status then
  for c in
   select * from public.courier_incentive_campaigns x
   where x.organization_id=new.provider_organization_id and x.is_active
    and new.delivered_at between x.starts_at and x.ends_at
  loop
   if (select count(*) from public.delivery_courier_assignments a
       where a.provider_organization_id=new.provider_organization_id
        and a.courier_user_id=new.courier_user_id and a.status='delivered'
        and a.delivered_at between c.starts_at and c.ends_at)>=c.target_completed_deliveries then
    insert into public.courier_incentive_awards(
     campaign_id,organization_id,courier_user_id,completed_deliveries,reward_egp,status
    ) values(
     c.id,new.provider_organization_id,new.courier_user_id,c.target_completed_deliveries,c.reward_egp,'pending_review'
    ) on conflict(campaign_id,courier_user_id) do nothing returning id into v_award;
    if v_award is not null then
     insert into public.courier_wallet_ledger(
      organization_id,courier_user_id,entry_type,amount_egp,status,description,idempotency_key,created_by
     ) values(
      new.provider_organization_id,new.courier_user_id,'bonus',c.reward_egp,'pending_review',
      'مكافأة حملة: '||c.name,'campaign:'||c.id::text||':courier:'||new.courier_user_id::text,null
     ) on conflict do nothing;
    end if;
    v_award:=null;
   end if;
  end loop;
 end if;
 return new;
end;
$$;
drop trigger if exists award_completed_courier_campaigns_trigger on public.delivery_courier_assignments;
create trigger award_completed_courier_campaigns_trigger
after update of status on public.delivery_courier_assignments
for each row execute function private.award_completed_courier_campaigns();

create or replace function public.review_courier_incentive_award(
 p_award_id uuid,p_decision text
)
returns void language plpgsql security definer set search_path=''
as $$
declare v_award public.courier_incentive_awards%rowtype;
begin
 select * into v_award from public.courier_incentive_awards where id=p_award_id for update;
 if v_award.id is null or not private.has_org_role(v_award.organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 if p_decision not in ('earned','reversed') or v_award.status<>'pending_review' then
  raise exception 'Award cannot be reviewed in its current state';
 end if;
 update public.courier_incentive_awards set status=p_decision where id=p_award_id;
 update public.courier_wallet_ledger set status=case when p_decision='earned' then 'posted' else 'reversed' end,
  reviewed_by=(select auth.uid()),reviewed_at=now()
 where organization_id=v_award.organization_id and courier_user_id=v_award.courier_user_id
  and idempotency_key='campaign:'||v_award.campaign_id::text||':courier:'||v_award.courier_user_id::text;
end;
$$;

revoke all on function public.create_courier_incentive_campaign(uuid,text,text,timestamptz,timestamptz,integer,numeric) from public,anon;
revoke all on function public.list_courier_incentive_campaigns(uuid) from public,anon;
revoke all on function public.review_courier_incentive_award(uuid,text) from public,anon;
grant execute on function public.create_courier_incentive_campaign(uuid,text,text,timestamptz,timestamptz,integer,numeric) to authenticated;
grant execute on function public.list_courier_incentive_campaigns(uuid) to authenticated;
grant execute on function public.review_courier_incentive_award(uuid,text) to authenticated;

create or replace function public.list_company_courier_incentive_awards(p_organization_id uuid)
returns setof public.courier_incentive_awards
language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 return query select * from public.courier_incentive_awards
 where organization_id=p_organization_id order by created_at desc limit 200;
end;
$$;
revoke all on function public.list_company_courier_incentive_awards(uuid) from public,anon;
grant execute on function public.list_company_courier_incentive_awards(uuid) to authenticated;

create or replace function public.get_my_courier_campaign_progress(p_organization_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=(select auth.uid()); v_result jsonb;
begin
 if v_user is null or not private.is_org_member(p_organization_id) then
  raise exception 'Courier membership required' using errcode='42501';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',c.id,'name',c.name,'description',c.description,'starts_at',c.starts_at,'ends_at',c.ends_at,
  'target',c.target_completed_deliveries,'reward_egp',c.reward_egp,
  'completed',coalesce((select count(*) from public.delivery_courier_assignments a
   where a.provider_organization_id=p_organization_id and a.courier_user_id=v_user
    and a.status='delivered' and a.delivered_at between c.starts_at and c.ends_at),0)
 ) order by c.starts_at),'[]'::jsonb) into v_result
 from public.courier_incentive_campaigns c
 where c.organization_id=p_organization_id and c.is_active and c.ends_at>=now();
 return coalesce(v_result,'[]'::jsonb);
end;
$$;
revoke all on function public.get_my_courier_campaign_progress(uuid) from public,anon;
grant execute on function public.get_my_courier_campaign_progress(uuid) to authenticated;
