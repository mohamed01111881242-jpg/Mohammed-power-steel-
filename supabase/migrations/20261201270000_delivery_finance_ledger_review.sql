-- Separate auditable settlement ledger for delivery company commission and Maaref platform fee.
create table if not exists public.delivery_finance_ledger (
 id uuid primary key default gen_random_uuid(),
 delivery_request_id uuid not null references public.service_requests(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 party_type text not null check(party_type in ('delivery_company','platform')),
 amount_egp numeric(12,2) not null check(amount_egp>=0),
 status text not null default 'pending_review' check(status in ('pending_review','posted','disputed','reversed')),
 description text not null,
 created_at timestamptz not null default now(),
 reviewed_by uuid references auth.users(id),
 reviewed_at timestamptz,
 unique(delivery_request_id,party_type)
);
create index if not exists delivery_finance_ledger_org_idx
 on public.delivery_finance_ledger(organization_id,created_at desc);
alter table public.delivery_finance_ledger enable row level security;
revoke all on public.delivery_finance_ledger from public,anon,authenticated;

create or replace function private.create_delivery_finance_ledger_entries()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if new.company_amount_egp>0 then
  insert into public.delivery_finance_ledger(
   delivery_request_id,organization_id,party_type,amount_egp,status,description
  ) values(new.delivery_request_id,new.organization_id,'delivery_company',
   new.company_amount_egp,'pending_review','عمولة شركة التوصيل من أجرة خدمة مكتملة')
  on conflict(delivery_request_id,party_type) do nothing;
 end if;
 if new.platform_amount_egp>0 then
  insert into public.delivery_finance_ledger(
   delivery_request_id,organization_id,party_type,amount_egp,status,description
  ) values(new.delivery_request_id,new.organization_id,'platform',
   new.platform_amount_egp,'pending_review','حصة منصة معارف من أجرة خدمة مكتملة')
  on conflict(delivery_request_id,party_type) do nothing;
 end if;
 return new;
end;
$$;
drop trigger if exists delivery_finance_ledger_after_settlement on public.delivery_fee_settlements;
create trigger delivery_finance_ledger_after_settlement
after insert on public.delivery_fee_settlements
for each row execute function private.create_delivery_finance_ledger_entries();

create or replace function public.list_company_delivery_fee_settlements(p_organization_id uuid)
returns table(
 settlement_id uuid,delivery_request_id uuid,courier_user_id uuid,
 delivery_fee_egp numeric,courier_amount_egp numeric,company_amount_egp numeric,
 platform_amount_egp numeric,pay_model text,status text,created_at timestamptz
) language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.has_org_role(p_organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 return query select s.id,s.delivery_request_id,s.courier_user_id,
  s.delivery_fee_egp,s.courier_amount_egp,s.company_amount_egp,
  s.platform_amount_egp,s.pay_model,s.status,s.created_at
 from public.delivery_fee_settlements s
 where s.organization_id=p_organization_id order by s.created_at desc limit 200;
end;
$$;

create or replace function public.review_company_delivery_fee_settlement(
 p_settlement_id uuid,p_decision text
)
returns void language plpgsql security definer set search_path=''
as $$
declare v public.delivery_fee_settlements%rowtype;
begin
 select * into v from public.delivery_fee_settlements where id=p_settlement_id for update;
 if v.id is null or not private.has_org_role(v.organization_id,array['owner','admin','manager']) then
  raise exception 'Company manager access required' using errcode='42501';
 end if;
 if v.status<>'pending_review' or p_decision not in ('approved','rejected') then
  raise exception 'Settlement is not awaiting company review';
 end if;
 update public.delivery_fee_settlements set
  status=case when p_decision='approved' then 'posted' else 'reversed' end,
  reviewed_by=(select auth.uid()),reviewed_at=now()
 where id=p_settlement_id;
 update public.courier_wallet_ledger set
  status=case when p_decision='approved' then 'posted' else 'reversed' end,
  reviewed_by=(select auth.uid()),reviewed_at=now()
 where delivery_request_id=v.delivery_request_id and courier_user_id=v.courier_user_id
  and entry_type='earning' and status='pending_review';
 update public.delivery_finance_ledger set
  status=case when p_decision='approved' then 'posted' else 'reversed' end,
  reviewed_by=(select auth.uid()),reviewed_at=now()
 where delivery_request_id=v.delivery_request_id and party_type='delivery_company'
  and status='pending_review';
 if p_decision='rejected' then
  update public.delivery_finance_ledger set status='reversed',
   reviewed_by=(select auth.uid()),reviewed_at=now()
  where delivery_request_id=v.delivery_request_id and party_type='platform'
   and status='pending_review';
 end if;
end;
$$;

create or replace function public.review_platform_delivery_fee(
 p_delivery_request_id uuid,p_decision text
)
returns void language plpgsql security definer set search_path=''
as $$
begin
 if not private.is_platform_admin() then
  raise exception 'Maaref platform administrator access required' using errcode='42501';
 end if;
 if p_decision not in ('approved','rejected') then raise exception 'Invalid review decision'; end if;
 update public.delivery_finance_ledger set
  status=case when p_decision='approved' then 'posted' else 'reversed' end,
  reviewed_by=(select auth.uid()),reviewed_at=now()
 where delivery_request_id=p_delivery_request_id and party_type='platform' and status='pending_review';
 if not found then raise exception 'No pending platform fee entry found'; end if;
end;
$$;

revoke all on function public.list_company_delivery_fee_settlements(uuid) from public,anon;
revoke all on function public.review_company_delivery_fee_settlement(uuid,text) from public,anon;
revoke all on function public.review_platform_delivery_fee(uuid,text) from public,anon;
grant execute on function public.list_company_delivery_fee_settlements(uuid) to authenticated;
grant execute on function public.review_company_delivery_fee_settlement(uuid,text) to authenticated;
grant execute on function public.review_platform_delivery_fee(uuid,text) to authenticated;

create or replace function public.list_pending_platform_delivery_fees()
returns table(
 delivery_request_id uuid,organization_id uuid,company_name text,
 amount_egp numeric,status text,description text,created_at timestamptz
) language plpgsql stable security definer set search_path=''
as $$
begin
 if not private.is_platform_admin() then
  raise exception 'Maaref platform administrator access required' using errcode='42501';
 end if;
 return query select l.delivery_request_id,l.organization_id,o.name,
  l.amount_egp,l.status,l.description,l.created_at
 from public.delivery_finance_ledger l
 join public.organizations o on o.id=l.organization_id
 where l.party_type='platform' and l.status in ('pending_review','disputed')
 order by l.created_at desc limit 500;
end;
$$;
revoke all on function public.list_pending_platform_delivery_fees() from public,anon;
grant execute on function public.list_pending_platform_delivery_fees() to authenticated;
