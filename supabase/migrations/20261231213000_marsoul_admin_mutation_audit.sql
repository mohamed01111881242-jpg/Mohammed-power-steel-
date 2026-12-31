-- Append-only audit trail for administrative records that are not delivery-job events.
create table public.marsoul_admin_audit_log (
  id uuid primary key default gen_random_uuid(),
  entity_type text not null check (entity_type in ('courier_profile','courier_document','payout_request')),
  entity_id uuid not null,
  actor_user_id uuid references auth.users(id),
  action text not null,
  before_state jsonb not null default '{}',
  after_state jsonb not null default '{}',
  created_at timestamptz not null default now()
);
create index marsoul_admin_audit_recent on public.marsoul_admin_audit_log(created_at desc,id desc);
alter table public.marsoul_admin_audit_log enable row level security;
revoke all on public.marsoul_admin_audit_log from public,anon,authenticated;

create or replace function public.marsoul_capture_admin_audit()
returns trigger language plpgsql security definer set search_path=''
as $trigger$
declare
  v_before jsonb := '{}'::jsonb;
  v_after jsonb := '{}'::jsonb;
  v_entity text := tg_argv[0];
  v_id uuid;
  v_action text;
begin
  if tg_op='UPDATE' then
    if v_entity='courier_profile' then
      if old.approval_status is not distinct from new.approval_status
         and old.reviewed_by is not distinct from new.reviewed_by
         and old.review_note is not distinct from new.review_note then return new; end if;
      v_id:=new.user_id; v_action:='تغيير اعتماد المندوب';
      v_before:=jsonb_build_object('approval_status',old.approval_status);
      v_after:=jsonb_build_object('approval_status',new.approval_status,'reviewed_by',new.reviewed_by,'review_note',new.review_note);
    elsif v_entity='courier_document' then
      if old.review_status is not distinct from new.review_status
         and old.reviewed_by is not distinct from new.reviewed_by
         and old.review_note is not distinct from new.review_note then return new; end if;
      v_id:=new.id; v_action:='مراجعة مستند مندوب';
      v_before:=jsonb_build_object('review_status',old.review_status);
      v_after:=jsonb_build_object('courier_user_id',new.courier_user_id,'review_status',new.review_status,'reviewed_by',new.reviewed_by,'review_note',new.review_note);
    elsif v_entity='payout_request' then
      if old.status is not distinct from new.status
         and old.reviewed_by is not distinct from new.reviewed_by
         and old.review_note is not distinct from new.review_note
         and old.paid_at is not distinct from new.paid_at then return new; end if;
      v_id:=new.id; v_action:='تغيير حالة طلب صرف';
      v_before:=jsonb_build_object('status',old.status);
      v_after:=jsonb_build_object('courier_user_id',new.courier_user_id,'status',new.status,'amount_egp',new.amount_egp,'payout_method',new.payout_method,'reviewed_by',new.reviewed_by,'review_note',new.review_note,'paid_at',new.paid_at);
    else
      raise exception 'Unsupported audit entity';
    end if;
    insert into public.marsoul_admin_audit_log(entity_type,entity_id,actor_user_id,action,before_state,after_state)
    values(v_entity,v_id,(select auth.uid()),v_action,v_before,v_after);
  end if;
  return new;
end;
$trigger$;

drop trigger if exists marsoul_audit_courier_profile on public.marsoul_courier_profiles;
create trigger marsoul_audit_courier_profile after update of approval_status,reviewed_by,review_note
on public.marsoul_courier_profiles for each row execute function public.marsoul_capture_admin_audit('courier_profile');

drop trigger if exists marsoul_audit_courier_document on public.marsoul_courier_documents;
create trigger marsoul_audit_courier_document after update of review_status,reviewed_by,review_note
on public.marsoul_courier_documents for each row execute function public.marsoul_capture_admin_audit('courier_document');

drop trigger if exists marsoul_audit_payout_request on public.marsoul_courier_payout_requests;
create trigger marsoul_audit_payout_request after update of status,reviewed_by,review_note,paid_at
on public.marsoul_courier_payout_requests for each row execute function public.marsoul_capture_admin_audit('payout_request');

create or replace function public.marsoul_admin_list_audit_log()
returns table(audit_id uuid,entity_type text,entity_id uuid,actor_label text,action text,
  before_state jsonb,after_state jsonb,created_at timestamptz)
language plpgsql stable security definer set search_path=''
as $function$
begin
  if (select auth.uid()) is null or not coalesce((select private.is_platform_admin()),false) then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  return query
  select l.id,l.entity_type,l.entity_id,
    coalesce(nullif(trim(u.raw_user_meta_data->>'full_name'),''),nullif(trim(u.email),''),case when l.actor_user_id is not null then left(l.actor_user_id::text,8) end,'النظام'),
    l.action,l.before_state,l.after_state,l.created_at
  from public.marsoul_admin_audit_log l
  left join auth.users u on u.id=l.actor_user_id
  order by l.created_at desc,l.id desc limit 250;
end;
$function$;
revoke all on function public.marsoul_capture_admin_audit() from public,anon,authenticated;
revoke all on function public.marsoul_admin_list_audit_log() from public,anon;
grant execute on function public.marsoul_admin_list_audit_log() to authenticated;
