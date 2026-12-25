
create or replace function public.admin_list_notification_batches()
returns table(
 batch_id uuid,title text,body text,target_type text,sector text,created_at timestamptz,
 recipient_count bigint,read_count bigint,push_sent bigint,push_pending bigint,
 whatsapp_sent bigint,whatsapp_pending bigint,whatsapp_failed bigint
)
language plpgsql security definer set search_path=''
as $$
begin
 if not coalesce(private.has_platform_permission('reports.read'),false) then raise exception 'غير مصرح لك بعرض سجل الإشعارات'; end if;
 return query
 select (n.payload->>'batch_id')::uuid,
  min(n.title),min(n.body),min(n.payload->>'target_type'),min(n.payload->>'sector'),max(n.created_at),
  count(distinct n.id),count(distinct n.id) filter(where n.read_at is not null),
  count(distinct j.id) filter(where j.channel='push' and j.status='sent'),
  count(distinct j.id) filter(where j.channel='push' and j.status in ('pending','processing')),
  count(distinct j.id) filter(where j.channel='whatsapp' and j.status='sent'),
  count(distinct j.id) filter(where j.channel='whatsapp' and j.status in ('pending','processing')),
  count(distinct j.id) filter(where j.channel='whatsapp' and j.status='failed')
 from public.maaref_notifications n
 left join public.maaref_notification_jobs j on j.notification_id=n.id
 where n.payload->>'source'='admin' and nullif(n.payload->>'batch_id','') is not null
 group by (n.payload->>'batch_id')::uuid
 order by max(n.created_at) desc limit 30;
end;
$$;
revoke all on function public.admin_list_notification_batches() from public;
grant execute on function public.admin_list_notification_batches() to authenticated;
