-- Customer-held delivery code verification for freelance Marsool completion.
-- The plaintext code is returned only to the authenticated customer at issuance and is never stored.
create table private.marsool_delivery_verification (
  request_id uuid primary key references public.marsool_delivery_requests(id) on delete restrict,
  code_salt uuid not null,
  code_hash text not null check (code_hash ~ '^[0-9a-f]{32}$'),
  issued_at timestamptz not null,
  expires_at timestamptz not null,
  attempts integer not null default 0 check (attempts between 0 and 5),
  locked_until timestamptz,
  issue_window_started_at timestamptz not null,
  issue_count_in_window integer not null default 1 check (issue_count_in_window between 1 and 5),
  consumed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (expires_at > issued_at)
);
alter table private.marsool_delivery_verification enable row level security;
revoke all on private.marsool_delivery_verification from public,anon,authenticated;

create or replace function public.marsool_customer_issue_delivery_code(p_request_id uuid)
returns jsonb
language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid := (select auth.uid());
 v_request public.marsool_delivery_requests%rowtype;
 v_row private.marsool_delivery_verification%rowtype;
 v_code text;
 v_random bytea;
 v_salt uuid := gen_random_uuid();
 v_now timestamptz := now();
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_request_id is null then raise exception 'Request is required' using errcode='22023'; end if;
 select * into v_request from public.marsool_delivery_requests
 where id=p_request_id and customer_user_id=v_actor for update;
 if not found then raise exception 'Customer request not found' using errcode='P0002'; end if;
 if v_request.request_status <> 'in_transit' then
  raise exception 'Delivery code is available only after the courier starts transit';
 end if;
 if not exists(select 1 from public.marsool_dispatch_assignments
  where request_id=p_request_id and courier_kind='freelance' and assignment_status='accepted') then
  raise exception 'An accepted freelance Marsool courier assignment is required before issuing a delivery code';
 end if;
 select * into v_row from private.marsool_delivery_verification
 where request_id=p_request_id for update;
 if found then
  if v_row.consumed_at is not null then
   raise exception 'Delivery code has already been used';
  end if;
  if v_row.locked_until is not null and v_row.locked_until>v_now then
   raise exception 'Delivery code is temporarily locked after repeated invalid attempts';
  end if;
  if v_row.issued_at>v_now-interval '60 seconds' then
   raise exception 'Please wait before requesting a replacement delivery code';
  end if;
  if v_row.issue_window_started_at>v_now-interval '1 hour' then
   if v_row.issue_count_in_window>=5 then
    raise exception 'Delivery code issue limit reached; try again later';
   end if;
  else
   update private.marsool_delivery_verification
    set issue_window_started_at=v_now,issue_count_in_window=0
    where request_id=p_request_id;
  end if;
 end if;
 -- Derive six decimal digits from 48 random UUID bits; only a salted hash is persisted.
 v_random:=decode(substr(replace(gen_random_uuid()::text,'-',''),1,12),'hex');
 v_code:=lpad(((
  get_byte(v_random,0)::bigint*1099511627776+
  get_byte(v_random,1)::bigint*4294967296+
  get_byte(v_random,2)::bigint*16777216+
  get_byte(v_random,3)::bigint*65536+
  get_byte(v_random,4)::bigint*256+
  get_byte(v_random,5)::bigint
 ) % 1000000)::text,6,'0');
 if not found then
  insert into private.marsool_delivery_verification(
   request_id,code_salt,code_hash,issued_at,expires_at,attempts,
   issue_window_started_at,issue_count_in_window
  ) values(p_request_id,v_salt,md5(v_salt::text||':'||v_code),v_now,v_now+interval '30 minutes',0,v_now,1);
 else
  update private.marsool_delivery_verification
  set code_salt=v_salt,code_hash=md5(v_salt::text||':'||v_code),
   issued_at=v_now,expires_at=v_now+interval '30 minutes',attempts=0,
   locked_until=null,issue_count_in_window=case
    when issue_window_started_at>v_now-interval '1 hour' then issue_count_in_window+1 else 1 end,
   issue_window_started_at=case
    when issue_window_started_at>v_now-interval '1 hour' then issue_window_started_at else v_now end,
   updated_at=v_now
  where request_id=p_request_id;
 end if;
 insert into public.marsool_dispatch_events(
  request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key
 ) values(p_request_id,v_actor,'customer_delivery_code_issued','in_transit','in_transit',
  jsonb_build_object('issued_at',v_now,'expires_at',v_now+interval '30 minutes'),
  'delivery-code-issued:'||gen_random_uuid()::text);
 return jsonb_build_object('request_id',p_request_id,'delivery_code',v_code,
  'expires_at',v_now+interval '30 minutes','message','Share this code with the courier only when the parcel is physically handed over.');
end;
$function$;

create or replace function public.marsool_freelance_confirm_delivery(
 p_request_id uuid,p_delivery_code text,p_idempotency_key text
) returns jsonb
language plpgsql security definer set search_path=''
as $function$
declare
 v_actor uuid := (select auth.uid());
 v_request public.marsool_delivery_requests%rowtype;
 v_assignment public.marsool_dispatch_assignments%rowtype;
 v_code private.marsool_delivery_verification%rowtype;
 v_now timestamptz:=now();
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_request_id is null or char_length(trim(coalesce(p_delivery_code,'')))<>6
   or p_delivery_code !~ '^[0-9]{6}$'
   or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 128 then
  raise exception 'Request, six-digit delivery code and idempotency key are required' using errcode='22023';
 end if;
 select * into v_request from public.marsool_delivery_requests where id=p_request_id for update;
 if not found then raise exception 'Marsool request not found' using errcode='P0002'; end if;
 select * into v_assignment from public.marsool_dispatch_assignments
 where request_id=p_request_id and courier_user_id=v_actor
  and courier_kind='freelance' and assignment_status in ('accepted','completed') for update;
 if not found then raise exception 'Only the assigned freelance courier may confirm delivery' using errcode='42501'; end if;
 if v_request.request_status='delivered' then
  if exists(select 1 from public.marsool_dispatch_events
   where idempotency_key=trim(p_idempotency_key) and request_id=p_request_id
    and actor_user_id=v_actor and event_type='freelance_delivery_code_verified') then
   return jsonb_build_object('request_id',p_request_id,'status','delivered','replayed',true);
  end if;
  raise exception 'Delivery has already been confirmed';
 end if;
 if v_request.request_status<>'in_transit' then
  raise exception 'Request must be in transit before delivery confirmation';
 end if;
 select * into v_code from private.marsool_delivery_verification
 where request_id=p_request_id for update;
 if not found or v_code.consumed_at is not null or v_code.expires_at<=v_now then
  return jsonb_build_object('request_id',p_request_id,'status','code_invalid_or_expired','verified',false);
 end if;
 if v_code.locked_until is not null and v_code.locked_until>v_now then
  return jsonb_build_object('request_id',p_request_id,'status','code_temporarily_locked','verified',false);
 end if;
 if v_code.code_hash<>md5(v_code.code_salt::text||':'||trim(p_delivery_code)) then
  update private.marsool_delivery_verification
  set attempts=least(attempts+1,5),
   locked_until=case when attempts+1>=5 then v_now+interval '15 minutes' else null end,
   updated_at=v_now
  where request_id=p_request_id;
  return jsonb_build_object('request_id',p_request_id,'status','invalid_code',
   'verified',false,'attempts_remaining',greatest(0,4-v_code.attempts));
 end if;
 update private.marsool_delivery_verification set consumed_at=v_now,updated_at=v_now
 where request_id=p_request_id and consumed_at is null;
 update public.marsool_delivery_requests set request_status='delivered',updated_at=v_now
 where id=p_request_id and request_status='in_transit';
 update public.marsool_dispatch_assignments set assignment_status='completed',responded_at=v_now
 where id=v_assignment.id and assignment_status='accepted';
 insert into public.marsool_dispatch_events(
  request_id,assignment_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key
 ) values(p_request_id,v_assignment.id,v_actor,'freelance_delivery_code_verified',
  'in_transit','delivered',jsonb_build_object('verified_at',v_now,'verification_method','customer_delivery_code'),
  trim(p_idempotency_key));
 return jsonb_build_object('request_id',p_request_id,'status','delivered','verified',true,'replayed',false);
end;
$function$;

create or replace function private.guard_marsool_delivery_requires_verified_code()
returns trigger language plpgsql set search_path=''
as $function$
begin
 if new.request_status='delivered' and old.request_status is distinct from 'delivered'
  and not exists(select 1 from private.marsool_delivery_verification v
   where v.request_id=new.id and v.consumed_at is not null) then
  raise exception 'Marsool delivery cannot be completed without a verified customer delivery code';
 end if;
 return new;
end;
$function$;
revoke all on function private.guard_marsool_delivery_requires_verified_code() from public,anon,authenticated;
create trigger marsool_delivery_requires_verified_code
before update of request_status on public.marsool_delivery_requests
for each row execute function private.guard_marsool_delivery_requires_verified_code();

revoke all on function public.marsool_customer_issue_delivery_code(uuid) from public,anon;
revoke all on function public.marsool_freelance_confirm_delivery(uuid,text,text) from public,anon;
grant execute on function public.marsool_customer_issue_delivery_code(uuid) to authenticated;
grant execute on function public.marsool_freelance_confirm_delivery(uuid,text,text) to authenticated;

comment on function public.marsool_customer_issue_delivery_code(uuid) is
 'Issues or replaces a six-digit customer-only delivery code after the assigned courier starts transit. The plaintext is returned once and never stored.';
comment on function public.marsool_freelance_confirm_delivery(uuid,text,text) is
 'Only the assigned freelance courier can complete an in-transit request with the customer six-digit code; attempts are rate-limited and verification is atomic.';
