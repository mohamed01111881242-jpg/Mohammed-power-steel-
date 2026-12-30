-- Run only after a complete, provenance-verified disposable migration replay.
\set ON_ERROR_STOP on

do $$
declare
  v_check text;
begin
  select with_check into v_check
  from pg_policies
  where schemaname='public'
    and tablename='courier_application_documents'
    and policyname='courier_application_documents_owner_insert';

  if not found
     or position('member_role' in lower(coalesce(v_check,''))) = 0
     or position('delivery_courier_profiles' in lower(coalesce(v_check,''))) = 0
     or position('organization_id' in lower(coalesce(v_check,''))) = 0 then
    raise exception 'Courier document metadata insert policy must require registered courier staff and organization scope';
  end if;

  select with_check into v_check
  from pg_policies
  where schemaname='storage'
    and tablename='objects'
    and policyname='courier_application_documents_storage_insert';

  if not found
     or position('member_role' in lower(coalesce(v_check,''))) = 0
     or position('delivery_courier_profiles' in lower(coalesce(v_check,''))) = 0
     or position('foldername' in lower(coalesce(v_check,''))) = 0
     or position('courier-application-documents' in lower(coalesce(v_check,''))) = 0 then
    raise exception 'Private courier Storage insert policy must require registered courier staff and owner-folder scope';
  end if;
end;
$$;

select 'courier document upload role-scope runtime catalog assertions passed' as result;
