-- Complete the private-document review path for authorized Maaref administrators.
create or replace function private.marsoul_can_delete_courier_document(p_path text)
returns boolean
language sql stable security definer set search_path=''
as $$
  select split_part(coalesce(p_path,''),'/',1)=(select auth.uid())::text
    and not exists(
      select 1 from public.marsoul_courier_documents d
      where d.storage_path=p_path and d.review_status<>'pending'
    );
$$;
revoke all on function private.marsoul_can_delete_courier_document(text) from public,anon;
grant execute on function private.marsoul_can_delete_courier_document(text) to authenticated;

drop policy if exists marsoul_courier_docs_delete_own_pending on storage.objects;
drop policy if exists marsoul_courier_docs_delete_own_unsubmitted_or_pending on storage.objects;
create policy marsoul_courier_docs_delete_own_unsubmitted_or_pending
on storage.objects for delete to authenticated
using (
  bucket_id='marsoul-courier-documents'
  and (select private.marsoul_can_delete_courier_document(name))
);

create or replace function public.marsoul_admin_list_courier_documents(p_courier_user_id uuid)
returns table(
  document_id uuid,
  document_type text,
  storage_path text,
  original_file_name text,
  mime_type text,
  size_bytes bigint,
  review_status text,
  created_at timestamptz
)
language plpgsql stable security definer set search_path=''
as $$
begin
  if not (select private.is_platform_admin()) then
    raise exception 'Platform admin access required' using errcode='42501';
  end if;
  return query
    select d.id,d.document_type,d.storage_path,d.original_file_name,d.mime_type,
      d.size_bytes,d.review_status,d.created_at
    from public.marsoul_courier_documents d
    where d.courier_user_id=p_courier_user_id
    order by d.created_at,d.document_type;
end;
$$;

create or replace function public.marsoul_admin_review_courier_documents(
  p_courier_user_id uuid,
  p_decision text,
  p_note text default ''
) returns integer
language plpgsql security definer set search_path=''
as $$
declare v_count integer;
begin
  if not (select private.is_platform_admin()) then
    raise exception 'Platform admin access required' using errcode='42501';
  end if;
  if p_decision not in ('approved','rejected') then
    raise exception 'Invalid document review decision';
  end if;
  update public.marsoul_courier_documents
  set review_status=p_decision,
      reviewed_by=(select auth.uid()),
      reviewed_at=now(),
      review_note=left(coalesce(p_note,''),500)
  where courier_user_id=p_courier_user_id;
  get diagnostics v_count=row_count;
  if v_count=0 then raise exception 'No courier documents found'; end if;
  return v_count;
end;
$$;

revoke all on function public.marsoul_admin_list_courier_documents(uuid) from public,anon;
revoke all on function public.marsoul_admin_review_courier_documents(uuid,text,text) from public,anon;
grant execute on function public.marsoul_admin_list_courier_documents(uuid) to authenticated;
grant execute on function public.marsoul_admin_review_courier_documents(uuid,text,text) to authenticated;
