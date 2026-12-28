-- Prevent any direct status RPC or table update from marking the Maaref
-- restaurant-direct platform courier assignment delivered without the verified
-- one-time customer handoff code and the private photo/signature proof.
-- The handoff RPC inserts the proof and consumes the code before changing status,
-- so the guarded transition remains in the same database transaction.

create or replace function private.require_platform_handoff_proof_before_delivery()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.status = 'delivered' and old.status is distinct from new.status then
    if not exists (
      select 1
      from public.delivery_handoff_proofs p
      where p.assignment_source = 'platform'
        and p.assignment_id = new.id
        and p.delivery_request_id = new.delivery_request_id
        and p.courier_user_id = new.courier_user_id
        and p.proof_photo_url is not null
        and p.signature_text is not null
        and p.verified_at is not null
    ) or not exists (
      select 1
      from public.delivery_handoff_codes c
      where c.assignment_source = 'platform'
        and c.assignment_id = new.id
        and c.delivery_request_id = new.delivery_request_id
        and c.courier_user_id = new.courier_user_id
        and c.used_at is not null
    ) then
      raise exception 'يجب تأكيد رمز العميل وحفظ إثبات التسليم قبل إغلاق المهمة'
        using errcode = '23514';
    end if;
  end if;

  return new;
end;
$function$;

revoke all on function private.require_platform_handoff_proof_before_delivery()
  from public, anon, authenticated;

drop trigger if exists platform_delivery_requires_verified_handoff
  on public.platform_delivery_assignments;

create trigger platform_delivery_requires_verified_handoff
before update of status on public.platform_delivery_assignments
for each row
execute function private.require_platform_handoff_proof_before_delivery();
