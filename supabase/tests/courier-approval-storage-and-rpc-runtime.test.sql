-- Runtime catalog/ACL assertions after the full disposable migration replay.
\set ON_ERROR_STOP on

do $$
declare
  v_public boolean;
  v_size bigint;
  v_rls boolean;
begin
  select public,file_size_limit into v_public,v_size
  from storage.buckets where id='courier-application-documents';
  if not found or v_public is distinct from false or v_size is distinct from 10485760 then
    raise exception 'Courier application bucket must exist, be private, and enforce the 10 MiB limit';
  end if;

  select c.relrowsecurity into v_rls
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname='courier_application_documents';
  if v_rls is distinct from true then
    raise exception 'Courier application document metadata must have RLS enabled';
  end if;

  select c.relrowsecurity into v_rls
  from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname='courier_application_document_review_events';
  if v_rls is distinct from true then
    raise exception 'Courier document review events must have RLS enabled';
  end if;

  if has_table_privilege('authenticated','public.courier_application_document_review_events','SELECT')
     or has_table_privilege('authenticated','public.courier_application_document_review_events','UPDATE')
     or has_table_privilege('authenticated','public.courier_application_document_review_events','DELETE') then
    raise exception 'Authenticated users must not read or mutate the append-only review event table directly';
  end if;

  if has_table_privilege('authenticated','public.courier_application_documents','UPDATE')
     or has_table_privilege('authenticated','public.courier_application_documents','DELETE') then
    raise exception 'Courier clients must not mutate review metadata or delete submitted documents directly';
  end if;

  if has_function_privilege('anon','public.admin_review_courier_application_document(uuid,text,text)','EXECUTE')
     or has_function_privilege('anon','public.admin_review_company_courier_approval(uuid,uuid,text,text)','EXECUTE')
     or has_function_privilege('anon','public.admin_list_courier_application_documents(uuid)','EXECUTE') then
    raise exception 'Anonymous callers must not execute courier administration RPCs';
  end if;

  if not has_function_privilege('authenticated','public.admin_review_courier_application_document(uuid,text,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.admin_review_company_courier_approval(uuid,uuid,text,text)','EXECUTE')
     or not has_function_privilege('authenticated','public.admin_list_courier_application_documents(uuid)','EXECUTE') then
    raise exception 'Authenticated admin RPC grants are missing';
  end if;

  if not exists(select 1 from pg_policies where schemaname='storage' and tablename='objects'
    and policyname='courier_application_documents_storage_insert')
     or not exists(select 1 from pg_policies where schemaname='storage' and tablename='objects'
    and policyname='courier_application_documents_storage_read')
     or not exists(select 1 from pg_policies where schemaname='storage' and tablename='objects'
    and policyname='courier_application_documents_storage_delete') then
    raise exception 'Private courier document storage policies are incomplete';
  end if;

  if not exists(
    select 1 from pg_trigger t
    join pg_class c on c.oid=t.tgrelid
    join pg_namespace n on n.oid=c.relnamespace
    where not t.tgisinternal and n.nspname='public'
      and c.relname='platform_courier_profiles'
      and t.tgname='platform_courier_documents_required_for_approval'
      and t.tgfoid='public.require_courier_application_documents_before_approval()'::regprocedure
      and not t.tgisdisabled
  ) or not exists(
    select 1 from pg_trigger t
    join pg_class c on c.oid=t.tgrelid
    join pg_namespace n on n.oid=c.relnamespace
    where not t.tgisinternal and n.nspname='public'
      and c.relname='memberships'
      and t.tgname='company_courier_documents_required_for_approval'
      and t.tgfoid='public.require_courier_application_documents_before_approval()'::regprocedure
      and not t.tgisdisabled
  ) then
    raise exception 'Required-document approval guards are not attached to both courier account types';
  end if;

  if not exists(select 1 from pg_trigger where not tgisinternal and tgname='delivery_company_courier_platform_approval_presence')
     or not exists(select 1 from pg_trigger where not tgisinternal and tgname='delivery_company_courier_platform_approval_assignment')
     or not exists(select 1 from pg_trigger where not tgisinternal and tgname='platform_courier_approval_presence')
     or not exists(select 1 from pg_trigger where not tgisinternal and tgname='platform_courier_approval_assignment')
     or not exists(select 1 from pg_trigger where not tgisinternal and tgname='platform_courier_documents_required_for_approval')
     or not exists(select 1 from pg_trigger where not tgisinternal and tgname='company_courier_documents_required_for_approval')
     or not exists(select 1 from pg_trigger where not tgisinternal and tgname='courier_document_review_events_append_only') then
    raise exception 'One or more courier approval or audit triggers are missing';
  end if;
end;
$$;

select 'courier approval storage and RPC runtime assertions passed' as result;
