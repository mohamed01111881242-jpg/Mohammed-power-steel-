-- Unified manual payout requests for Egyptian e-wallets and InstaPay.
-- This workflow records requests and operator-confirmed outcomes only; it does not move money.
create table private.marsool_freelance_payout_requests (
 id uuid primary key default gen_random_uuid(),
 ledger_entry_id uuid not null references public.marsool_finance_ledger(id) on delete restrict,
 courier_user_id uuid not null references auth.users(id) on delete restrict,
 payout_method text not null check (payout_method in ('ewallet','instapay')),
 wallet_provider text,
 destination_identifier text not null,
 beneficiary_name text,
 amount numeric(12,2) not null check (amount>0),
 currency_code text not null check (currency_code='EGP'),
 status text not null default 'requested'
  check (status in ('requested','approved','processing','paid','failed','cancelled')),
 idempotency_key text not null unique,
 transfer_reference text,
 operator_note text,
 failure_reason text,
 requested_at timestamptz not null default now(),
 reviewed_by uuid references auth.users(id) on delete restrict,
 reviewed_at timestamptz,
 paid_at timestamptz,
 updated_at timestamptz not null default now(),
 constraint marsool_payout_method_destination_valid check (
  (payout_method='ewallet'
   and wallet_provider in ('vodafone_cash','orange_cash','etisalat_cash','we_pay')
   and destination_identifier ~ '^01[0125][0-9]{8}$')
  or
  (payout_method='instapay'
   and wallet_provider is null
   and destination_identifier ~ '^[A-Za-z0-9._-]{3,100}@[A-Za-z0-9.-]{2,100}$')
 )
);
create index marsool_freelance_payout_courier_idx
 on private.marsool_freelance_payout_requests(courier_user_id,requested_at desc);
create unique index marsool_freelance_one_active_payout_per_payable
 on private.marsool_freelance_payout_requests(ledger_entry_id)
 where status in ('requested','approved','processing');
create unique index marsool_freelance_one_paid_payout_per_payable
 on private.marsool_freelance_payout_requests(ledger_entry_id)
 where status='paid';

create table private.marsool_freelance_payout_events (
 id uuid primary key default gen_random_uuid(),
 payout_request_id uuid not null references private.marsool_freelance_payout_requests(id) on delete restrict,
 actor_user_id uuid references auth.users(id) on delete restrict,
 event_type text not null,
 previous_status text,
 resulting_status text not null,
 event_details jsonb not null default '{}'::jsonb,
 idempotency_key text not null unique,
 created_at timestamptz not null default now()
);
create or replace function private.guard_marsool_freelance_payout_events()
returns trigger language plpgsql set search_path=''
as $function$
begin
 raise exception 'Marsool payout audit events are append-only';
end;
$function$;
revoke all on function private.guard_marsool_freelance_payout_events() from public,anon,authenticated;
create trigger marsool_freelance_payout_events_append_only
before update or delete on private.marsool_freelance_payout_events
for each row execute function private.guard_marsool_freelance_payout_events();
revoke all on private.marsool_freelance_payout_requests,private.marsool_freelance_payout_events from public,anon,authenticated;

create or replace function public.marsool_freelance_request_payout(
 p_ledger_entry_id uuid,p_payout_method text,p_wallet_provider text,
 p_destination_identifier text,p_beneficiary_name text,p_idempotency_key text
) returns jsonb
language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=(select auth.uid());
 v_entry public.marsool_finance_ledger%rowtype;
 v_existing private.marsool_freelance_payout_requests%rowtype;
 v_id uuid;
 v_destination text:=trim(coalesce(p_destination_identifier,''));
 v_provider text:=nullif(trim(coalesce(p_wallet_provider,'')),'');
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_ledger_entry_id is null or p_idempotency_key is null
  or length(trim(p_idempotency_key)) not between 8 and 160 then
  raise exception 'A payable and idempotency key are required' using errcode='22023';
 end if;
 select * into v_entry from public.marsool_finance_ledger
 where id=p_ledger_entry_id and courier_user_id=v_actor and courier_kind='freelance'
  and entry_kind='freelance_courier_payable' for update;
 if not found then raise exception 'This payable does not belong to the signed-in freelance courier' using errcode='42501'; end if;
 -- Lock the payable before checking the idempotency key so concurrent retries replay cleanly.
 select * into v_existing from private.marsool_freelance_payout_requests
 where idempotency_key=trim(p_idempotency_key);
 if found then
  if v_existing.courier_user_id<>v_actor or v_existing.ledger_entry_id<>p_ledger_entry_id then
   raise exception 'Idempotency key conflicts with another payout request';
  end if;
  return jsonb_build_object('payout_request_id',v_existing.id,'status',v_existing.status,'replayed',true);
 end if;
 if v_entry.amount<=0 or v_entry.currency_code<>'EGP'
  or coalesce(v_entry.terms_snapshot->>'payable_status','unpaid')<>'unpaid' then
  raise exception 'Only positive unpaid EGP freelance payables can be requested';
 end if;
 if p_payout_method='ewallet' then
  if v_provider not in ('vodafone_cash','orange_cash','etisalat_cash','we_pay')
   or v_destination !~ '^01[0125][0-9]{8}$' then
   raise exception 'Choose a supported Egyptian wallet and enter its 11-digit mobile number' using errcode='22023';
  end if;
 elsif p_payout_method='instapay' then
  if v_provider is not null
   or v_destination !~ '^[A-Za-z0-9._-]{3,100}@[A-Za-z0-9.-]{2,100}$' then
   raise exception 'Enter a valid InstaPay IPA (name@bank)' using errcode='22023';
  end if;
 else
  raise exception 'Unsupported payout method' using errcode='22023';
 end if;
 if exists(select 1 from private.marsool_freelance_payout_requests
  where ledger_entry_id=p_ledger_entry_id and status in ('requested','approved','processing','paid')) then
  raise exception 'A payout request already exists for this payable';
 end if;
 insert into private.marsool_freelance_payout_requests(
  ledger_entry_id,courier_user_id,payout_method,wallet_provider,destination_identifier,
  beneficiary_name,amount,currency_code,idempotency_key
 ) values (
  p_ledger_entry_id,v_actor,p_payout_method,v_provider,v_destination,
  nullif(left(trim(coalesce(p_beneficiary_name,'')),120),''),v_entry.amount,v_entry.currency_code,
  trim(p_idempotency_key)
 ) returning id into v_id;
 insert into private.marsool_freelance_payout_events(
  payout_request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key
 ) values (
  v_id,v_actor,'payout_requested',null,'requested',
  jsonb_build_object('ledger_entry_id',p_ledger_entry_id,'method',p_payout_method,
   'wallet_provider',v_provider,'amount',v_entry.amount,'currency_code',v_entry.currency_code),
  'payout-requested:'||v_id::text
 );
 return jsonb_build_object('payout_request_id',v_id,'status','requested','amount',v_entry.amount,
  'currency_code',v_entry.currency_code,'automatic_transfer',false,'replayed',false);
end;
$function$;

create or replace function public.marsool_freelance_get_my_payouts()
returns table(payout_request_id uuid,ledger_entry_id uuid,amount numeric,currency_code text,
 payout_method text,wallet_provider text,destination_identifier text,status text,
 transfer_reference text,requested_at timestamptz,paid_at timestamptz)
language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=(select auth.uid());
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='42501'; end if;
 return query
 select p.id,p.ledger_entry_id,p.amount,p.currency_code,p.payout_method,p.wallet_provider,
  p.destination_identifier,p.status,p.transfer_reference,p.requested_at,p.paid_at
 from private.marsool_freelance_payout_requests p
 where p.courier_user_id=v_actor order by p.requested_at desc limit 100;
end;
$function$;

create or replace function public.marsool_support_get_freelance_payout_queue()
returns table(payout_request_id uuid,ledger_entry_id uuid,courier_user_id uuid,amount numeric,
 currency_code text,payout_method text,wallet_provider text,destination_identifier text,
 beneficiary_name text,status text,requested_at timestamptz,transfer_reference text)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if (select auth.uid()) is null or not public.admin_check_platform_permission('support.manage') then
  raise exception 'Marsool support management permission required' using errcode='42501';
 end if;
 return query select p.id,p.ledger_entry_id,p.courier_user_id,p.amount,p.currency_code,
  p.payout_method,p.wallet_provider,p.destination_identifier,p.beneficiary_name,p.status,
  p.requested_at,p.transfer_reference
 from private.marsool_freelance_payout_requests p
 where p.status in ('requested','approved','processing','failed')
 order by p.requested_at asc limit 200;
end;
$function$;

create or replace function public.marsool_support_update_freelance_payout(
 p_payout_request_id uuid,p_action text,p_transfer_reference text,p_note text
) returns jsonb
language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid:=(select auth.uid());
 v_payout private.marsool_freelance_payout_requests%rowtype;
 v_next text;
 v_ref text:=nullif(left(trim(coalesce(p_transfer_reference,'')),160),'');
 v_note text:=nullif(left(trim(coalesce(p_note,'')),500),'');
begin
 if v_actor is null or not public.admin_check_platform_permission('support.manage') then
  raise exception 'Marsool support management permission required' using errcode='42501';
 end if;
 select * into v_payout from private.marsool_freelance_payout_requests
 where id=p_payout_request_id for update;
 if not found then raise exception 'Payout request not found'; end if;
 v_next:=case p_action
  when 'approve' then 'approved'
  when 'processing' then 'processing'
  when 'paid' then 'paid'
  when 'failed' then 'failed'
  else null end;
 if v_next is null then raise exception 'Unsupported payout action' using errcode='22023'; end if;
 if (p_action='approve' and v_payout.status<>'requested')
  or (p_action='processing' and v_payout.status<>'approved')
  or (p_action='paid' and v_payout.status not in ('approved','processing'))
  or (p_action='failed' and v_payout.status not in ('requested','approved','processing')) then
  raise exception 'Invalid payout status transition';
 end if;
 if p_action='paid' and v_ref is null then
  raise exception 'A real transfer reference is required before marking payout paid';
 end if;
 if p_action='failed' and v_note is null then
  raise exception 'A failure reason is required';
 end if;
 update private.marsool_freelance_payout_requests
 set status=v_next,reviewed_by=v_actor,reviewed_at=now(),
  transfer_reference=case when p_action='paid' then v_ref else transfer_reference end,
  operator_note=coalesce(v_note,operator_note),
  failure_reason=case when p_action='failed' then v_note else failure_reason end,
  paid_at=case when p_action='paid' then now() else paid_at end,updated_at=now()
 where id=p_payout_request_id;
 insert into private.marsool_freelance_payout_events(
  payout_request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key
 ) values (
  p_payout_request_id,v_actor,'payout_'||p_action,v_payout.status,v_next,
  jsonb_build_object('transfer_reference',case when p_action='paid' then v_ref else null end,
   'note',v_note,'operator_confirmed_manual_transfer',p_action='paid'),
  'payout-'||p_action||':'||p_payout_request_id::text||':'||extract(epoch from clock_timestamp())::text
 );
 return jsonb_build_object('payout_request_id',p_payout_request_id,'status',v_next,
  'transfer_reference',case when p_action='paid' then v_ref else null end,
  'money_moved_by_platform_api',false);
end;
$function$;

create or replace function public.marsool_freelance_get_my_payables()
returns table(request_id uuid,assignment_id uuid,entry_id uuid,amount numeric,
 currency_code text,payable_status text,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=(select auth.uid());
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='42501'; end if;
 return query
 select l.request_id,l.assignment_id,l.id,l.amount,l.currency_code,
  coalesce(p.status,l.terms_snapshot->>'payable_status','unpaid'),l.created_at
 from public.marsool_finance_ledger l
 left join lateral (
  select x.status from private.marsool_freelance_payout_requests x
  where x.ledger_entry_id=l.id order by x.requested_at desc limit 1
 ) p on true
 where l.courier_user_id=v_actor and l.courier_kind='freelance'
  and l.entry_kind='freelance_courier_payable'
 order by l.created_at desc limit 100;
end;
$function$;

revoke all on function public.marsool_freelance_request_payout(uuid,text,text,text,text,text) from public,anon;
revoke all on function public.marsool_freelance_get_my_payouts() from public,anon;
revoke all on function public.marsool_support_get_freelance_payout_queue() from public,anon;
revoke all on function public.marsool_support_update_freelance_payout(uuid,text,text,text) from public,anon;
revoke all on function public.marsool_freelance_get_my_payables() from public,anon;
grant execute on function public.marsool_freelance_request_payout(uuid,text,text,text,text,text) to authenticated;
grant execute on function public.marsool_freelance_get_my_payouts() to authenticated;
grant execute on function public.marsool_support_get_freelance_payout_queue() to authenticated;
grant execute on function public.marsool_support_update_freelance_payout(uuid,text,text,text) to authenticated;
grant execute on function public.marsool_freelance_get_my_payables() to authenticated;

comment on table private.marsool_freelance_payout_requests is
 'Manual payout requests for approved freelance courier payables using Egyptian e-wallets or InstaPay. No payment API is invoked.';
