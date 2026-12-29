-- Versioned immutable compensation offers. Acceptance binds to the exact amount and terms; no money is posted here.
create table public.marsool_partner_assistance_offers (
 id uuid primary key default gen_random_uuid(),
 assistance_id uuid not null references public.marsool_partner_assistance(id) on delete restrict,
 partner_user_id uuid not null references public.marsool_courier_profiles(user_id) on delete restrict,
 offer_version integer not null check (offer_version > 0),
 amount numeric(12,2) not null check (amount >= 0),
 currency_code text not null default 'EGP' check (currency_code='EGP'),
 terms_snapshot jsonb not null check (jsonb_typeof(terms_snapshot)='object'),
 offer_status text not null default 'offered' check (offer_status in ('offered','accepted','declined','expired')),
 expires_at timestamptz not null,
 created_by uuid not null references auth.users(id) on delete restrict,
 idempotency_key text not null unique,
 accepted_at timestamptz,
 created_at timestamptz not null default now(),
 unique(assistance_id,offer_version),
 check(expires_at > created_at),
 check((offer_status='accepted' and accepted_at is not null) or (offer_status<>'accepted' and accepted_at is null))
);
create unique index marsool_one_open_compensation_offer on public.marsool_partner_assistance_offers(assistance_id) where offer_status='offered';
alter table public.marsool_partner_assistance_offers enable row level security;
revoke all on public.marsool_partner_assistance_offers from anon,authenticated;

create or replace function private.reject_marsool_compensation_offer_terms_mutation()
returns trigger language plpgsql set search_path=''
as $function$
begin
 if new.id is distinct from old.id or new.assistance_id is distinct from old.assistance_id
 or new.partner_user_id is distinct from old.partner_user_id or new.offer_version is distinct from old.offer_version
 or new.amount is distinct from old.amount or new.currency_code is distinct from old.currency_code
 or new.terms_snapshot is distinct from old.terms_snapshot or new.expires_at is distinct from old.expires_at
 or new.created_by is distinct from old.created_by or new.idempotency_key is distinct from old.idempotency_key
 or new.created_at is distinct from old.created_at then
  raise exception 'Compensation terms are immutable; issue a new version';
 end if;
 return new;
end;
$function$;
revoke all on function private.reject_marsool_compensation_offer_terms_mutation() from public, anon, authenticated;

create trigger marsool_compensation_offer_terms_immutable before update on public.marsool_partner_assistance_offers
for each row execute function private.reject_marsool_compensation_offer_terms_mutation();

create or replace function public.marsool_support_set_partner_compensation_offer(
 p_assistance_id uuid,p_amount numeric,p_currency_code text,p_terms_snapshot jsonb,
 p_expires_at timestamptz,p_idempotency_key text
) returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
 a public.marsool_partner_assistance%rowtype;
 o public.marsool_partner_assistance_offers%rowtype;
 v integer;
 snap jsonb;
begin
 if (select auth.uid()) is null or not public.admin_check_platform_permission('support.manage') then
  raise exception 'Marsool support management permission required' using errcode='42501';
 end if;
 if p_assistance_id is null or p_amount is null or p_amount<0 or coalesce(p_currency_code,'')<>'EGP'
 or p_terms_snapshot is null or jsonb_typeof(p_terms_snapshot)<>'object'
 or p_expires_at is null or p_expires_at<=now()
 or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 128 then
  raise exception 'Explicit nonnegative EGP amount, terms, future expiry and idempotency key required';
 end if;
 select * into a from public.marsool_partner_assistance where id=p_assistance_id for update;
 if not found or a.assistance_status<>'offered' or a.selected_partner_user_id is null then
  raise exception 'An open selected-partner invitation is required';
 end if;
 select * into o from public.marsool_partner_assistance_offers where idempotency_key=trim(p_idempotency_key);
 if found then
  if o.assistance_id<>p_assistance_id or o.partner_user_id<>a.selected_partner_user_id
  or o.amount<>p_amount or o.currency_code<>p_currency_code or o.terms_snapshot->'support_terms'<>p_terms_snapshot
  or o.expires_at<>p_expires_at then raise exception 'Idempotency key reused with different offer terms'; end if;
  return jsonb_build_object('offer_id',o.id,'offer_version',o.offer_version,'amount',o.amount,'currency_code',o.currency_code,'status',o.offer_status,'replayed',true);
 end if;
 if exists(select 1 from public.marsool_partner_assistance_offers where assistance_id=p_assistance_id and offer_status='offered') then
  raise exception 'An open compensation offer already exists';
 end if;
 select coalesce(max(offer_version),0)+1 into v from public.marsool_partner_assistance_offers where assistance_id=p_assistance_id;
 snap:=jsonb_build_object('schema_version',1,'offer_version',v,'amount',p_amount,'currency_code',p_currency_code,'support_terms',p_terms_snapshot,'expires_at',p_expires_at);
 insert into public.marsool_partner_assistance_offers(assistance_id,partner_user_id,offer_version,amount,currency_code,terms_snapshot,expires_at,created_by,idempotency_key)
 values(p_assistance_id,a.selected_partner_user_id,v,p_amount,p_currency_code,snap,p_expires_at,(select auth.uid()),trim(p_idempotency_key)) returning * into o;
 insert into public.marsool_partner_assistance_events(assistance_id,request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key)
 values(p_assistance_id,a.request_id,(select auth.uid()),'offer_sent','offered','offered',
 jsonb_build_object('offer_id',o.id,'offer_version',v,'partner_user_id',o.partner_user_id,'amount',p_amount,'currency_code',p_currency_code,'terms_snapshot',snap),
 trim(p_idempotency_key)||':comp-offer');
 return jsonb_build_object('offer_id',o.id,'offer_version',v,'amount',p_amount,'currency_code',p_currency_code,'status','offered','replayed',false);
end;
$function$;

create or replace function public.marsool_partner_respond_assistance(p_assistance_id uuid,p_accept boolean,p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
 a public.marsool_partner_assistance%rowtype;
 o public.marsool_partner_assistance_offers%rowtype;
 e public.marsool_partner_assistance_events%rowtype;
 ns text;
 ev text;
begin
 if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
 if p_assistance_id is null or p_accept is null or char_length(trim(coalesce(p_idempotency_key,''))) not between 8 and 128 then
  raise exception 'Assistance, response and idempotency key required';
 end if;
 select * into e from public.marsool_partner_assistance_events where idempotency_key=trim(p_idempotency_key);
 if found then
  if e.assistance_id<>p_assistance_id or e.actor_user_id is distinct from (select auth.uid())
  or e.event_type not in ('partner_accepted','partner_declined','offer_expired') then raise exception 'Response key belongs to another operation'; end if;
  return jsonb_build_object('assistance_id',p_assistance_id,'status',e.resulting_status,'replayed',true);
 end if;
 select * into a from public.marsool_partner_assistance where id=p_assistance_id for update;
 if not found then raise exception 'Assistance not found'; end if;
 if a.selected_partner_user_id is distinct from (select auth.uid()) then raise exception 'Only invited partner may respond' using errcode='42501'; end if;
 if a.assistance_status<>'offered' then raise exception 'Invitation is no longer open'; end if;
 select * into o from public.marsool_partner_assistance_offers
 where assistance_id=p_assistance_id and partner_user_id=(select auth.uid()) and offer_status='offered'
 order by offer_version desc limit 1 for update;
 if not found then raise exception 'Specific compensation offer required before response'; end if;
 if o.expires_at<=now() then
  update public.marsool_partner_assistance_offers set offer_status='expired' where id=o.id;
  update public.marsool_partner_assistance set assistance_status='expired' where id=p_assistance_id;
  insert into public.marsool_partner_assistance_events(assistance_id,request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key)
  values(p_assistance_id,a.request_id,(select auth.uid()),'offer_expired','offered','expired',jsonb_build_object('offer_id',o.id,'offer_version',o.offer_version),trim(p_idempotency_key));
  return jsonb_build_object('assistance_id',p_assistance_id,'status','expired','replayed',false);
 end if;
 ns:=case when p_accept then 'accepted' else 'declined' end;
 ev:=case when p_accept then 'partner_accepted' else 'partner_declined' end;
 update public.marsool_partner_assistance_offers set offer_status=ns,accepted_at=case when p_accept then now() else null end where id=o.id;
 update public.marsool_partner_assistance set assistance_status=ns,accepted_at=case when p_accept then now() else null end,
 agreed_compensation=case when p_accept then o.amount else null end,
 currency_code=case when p_accept then o.currency_code else 'EGP' end,
 compensation_snapshot=case when p_accept then o.terms_snapshot else null end
 where id=p_assistance_id;
 insert into public.marsool_partner_assistance_events(assistance_id,request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key)
 values(p_assistance_id,a.request_id,(select auth.uid()),ev,'offered',ns,
 jsonb_build_object('offer_id',o.id,'offer_version',o.offer_version,'amount',o.amount,'currency_code',o.currency_code),trim(p_idempotency_key));
 if p_accept then
  insert into public.marsool_partner_assistance_events(assistance_id,request_id,actor_user_id,event_type,previous_status,resulting_status,event_details,idempotency_key)
  values(p_assistance_id,a.request_id,(select auth.uid()),'compensation_agreed','offered','accepted',
  jsonb_build_object('offer_id',o.id,'offer_version',o.offer_version,'amount',o.amount,'currency_code',o.currency_code,'terms_snapshot',o.terms_snapshot),
  trim(p_idempotency_key)||':compensation-agreed');
 end if;
 return jsonb_build_object('assistance_id',p_assistance_id,'status',ns,'offer_id',o.id,'offer_version',o.offer_version,
 'agreed_compensation',case when p_accept then o.amount else null end,'currency_code',case when p_accept then o.currency_code else null end,'replayed',false);
end;
$function$;

revoke all on function public.marsool_support_set_partner_compensation_offer(uuid,numeric,text,jsonb,timestamptz,text) from public,anon;
grant execute on function public.marsool_support_set_partner_compensation_offer(uuid,numeric,text,jsonb,timestamptz,text) to authenticated;
revoke all on function public.marsool_partner_respond_assistance(uuid,boolean,text) from public,anon;
grant execute on function public.marsool_partner_respond_assistance(uuid,boolean,text) to authenticated;
comment on table public.marsool_partner_assistance_offers is 'Immutable versioned compensation terms; acceptance snapshots the exact offer and does not post funds.';
