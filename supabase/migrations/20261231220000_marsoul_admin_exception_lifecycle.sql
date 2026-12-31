-- Durable, idempotent exception follow-up. Additive only; never auto-resolves when a source disappears.
create table public.marsoul_admin_exceptions (
  id uuid primary key default gen_random_uuid(),
  exception_key text not null unique,
  source_type text not null check (source_type in ('job','payout','document','event')),
  source_id uuid not null,
  reason_code text not null,
  title text not null,
  details text not null default '',
  status text not null default 'open' check (status in ('open','acknowledged','resolved','reopened')),
  opened_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  acknowledged_at timestamptz,
  resolved_at timestamptz,
  assigned_to uuid references auth.users(id),
  last_actor uuid references auth.users(id),
  resolution_note text,
  source_last_seen_at timestamptz not null default now()
);
create index marsoul_admin_exceptions_queue on public.marsoul_admin_exceptions(status,opened_at);
alter table public.marsoul_admin_exceptions enable row level security;
revoke all on public.marsoul_admin_exceptions from public,anon,authenticated;

alter table public.marsoul_admin_audit_log drop constraint if exists marsoul_admin_audit_log_entity_type_check;
alter table public.marsoul_admin_audit_log add constraint marsoul_admin_audit_log_entity_type_check
 check (entity_type in ('courier_profile','courier_document','payout_request','exception'));

create or replace function public.marsoul_admin_sync_exceptions(p_items jsonb)
returns setof public.marsoul_admin_exceptions
language plpgsql security definer set search_path=''
as $function$
declare v_item jsonb; v_id uuid;
begin
 if (select auth.uid()) is null or not coalesce((select private.is_platform_admin()),false) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)>100 then
  raise exception 'Invalid exception batch' using errcode='22023';
 end if;
 for v_item in select value from jsonb_array_elements(p_items) loop
  if coalesce(v_item->>'exception_key','')='' or coalesce(v_item->>'title','')='' then
   raise exception 'Exception key and title are required' using errcode='22023';
  end if;
  insert into public.marsoul_admin_exceptions(exception_key,source_type,source_id,reason_code,title,details)
  values(v_item->>'exception_key',v_item->>'source_type',(v_item->>'source_id')::uuid,
    v_item->>'reason_code',left(v_item->>'title',240),left(coalesce(v_item->>'details',''),2000))
  on conflict(exception_key) do update set
    title=excluded.title,details=excluded.details,source_last_seen_at=now(),updated_at=now()
  returning id into v_id;
 end loop;
 return query select * from public.marsoul_admin_exceptions
  where exception_key in (select value->>'exception_key' from jsonb_array_elements(p_items))
  order by opened_at asc;
end;
$function$;

create or replace function public.marsoul_admin_transition_exception(
 p_exception_id uuid,p_action text,p_note text default null
)
returns public.marsoul_admin_exceptions
language plpgsql security definer set search_path=''
as $function$
declare v_old public.marsoul_admin_exceptions; v_new public.marsoul_admin_exceptions;
begin
 if (select auth.uid()) is null or not coalesce((select private.is_platform_admin()),false) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 select * into v_old from public.marsoul_admin_exceptions where id=p_exception_id for update;
 if not found then raise exception 'Exception not found' using errcode='P0002'; end if;
 if p_action not in ('acknowledge','resolve','reopen') then
  raise exception 'Unsupported exception action' using errcode='22023';
 end if;
 if p_action in ('resolve','reopen') and length(trim(coalesce(p_note,'')))<8 then
  raise exception 'A reason of at least 8 characters is required' using errcode='22023';
 end if;
 if p_action='acknowledge' then
  if v_old.status='resolved' then raise exception 'Resolved exception must be reopened first'; end if;
  update public.marsoul_admin_exceptions set status='acknowledged',assigned_to=auth.uid(),
   acknowledged_at=coalesce(acknowledged_at,now()),last_actor=auth.uid(),updated_at=now()
   where id=p_exception_id returning * into v_new;
 elsif p_action='resolve' then
  if v_old.status not in ('open','acknowledged','reopened') then raise exception 'Exception is not open'; end if;
  update public.marsoul_admin_exceptions set status='resolved',assigned_to=coalesce(assigned_to,auth.uid()),
   resolved_at=now(),last_actor=auth.uid(),resolution_note=trim(p_note),updated_at=now()
   where id=p_exception_id returning * into v_new;
 else
  if v_old.status<>'resolved' then raise exception 'Only resolved exceptions can be reopened'; end if;
  update public.marsoul_admin_exceptions set status='reopened',resolved_at=null,
   last_actor=auth.uid(),resolution_note=trim(p_note),updated_at=now()
   where id=p_exception_id returning * into v_new;
 end if;
 insert into public.marsoul_admin_audit_log(entity_type,entity_id,actor_user_id,action,before_state,after_state)
 values('exception',v_new.id,auth.uid(),'متابعة استثناء: '||p_action,
  jsonb_build_object('status',v_old.status,'resolution_note',v_old.resolution_note),
  jsonb_build_object('status',v_new.status,'assigned_to',v_new.assigned_to,'resolution_note',v_new.resolution_note));
 return v_new;
end;
$function$;

create or replace function public.marsoul_admin_list_exceptions()
returns setof public.marsoul_admin_exceptions
language plpgsql stable security definer set search_path=''
as $function$
begin
 if (select auth.uid()) is null or not coalesce((select private.is_platform_admin()),false) then
  raise exception 'Platform administrator access required' using errcode='42501';
 end if;
 return query select * from public.marsoul_admin_exceptions order by
  case status when 'open' then 0 when 'reopened' then 1 when 'acknowledged' then 2 else 3 end,
  opened_at asc limit 250;
end;
$function$;

revoke all on function public.marsoul_admin_sync_exceptions(jsonb) from public,anon;
revoke all on function public.marsoul_admin_transition_exception(uuid,text,text) from public,anon;
revoke all on function public.marsoul_admin_list_exceptions() from public,anon;
grant execute on function public.marsoul_admin_sync_exceptions(jsonb) to authenticated;
grant execute on function public.marsoul_admin_transition_exception(uuid,text,text) to authenticated;
grant execute on function public.marsoul_admin_list_exceptions() to authenticated;
