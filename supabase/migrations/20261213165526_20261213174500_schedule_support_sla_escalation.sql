
create or replace function private.escalate_overdue_support_cases()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare r record; v_count integer:=0; a record;
begin
  for r in
    update public.support_cases c
    set priority='urgent',escalation_notified_at=now(),updated_at=now()
    where c.sla_due_at is not null and c.sla_due_at<=now()
      and c.escalation_notified_at is null and c.status not in ('resolved','closed')
    returning c.id,c.subject,c.assigned_to,c.sector
  loop
    v_count:=v_count+1;
    for a in
      select user_id from public.platform_admins
      union
      select user_id from public.platform_admin_staff
      where is_active and 'support.manage'=any(permissions)
    loop
      perform private.queue_maaref_notification(a.user_id,'support_case_escalated:'||r.id::text||':'||a.user_id::text,
        'system','تذكرة دعم تجاوزت وقت الاستجابة','التذكرة "'||left(r.subject,140)||'" تجاوزت زمن الاستجابة المحدد.',
        'support.html',jsonb_build_object('case_id',r.id,'assigned_to',r.assigned_to,'sector',r.sector));
    end loop;
  end loop;
  return v_count;
end;
$$;
revoke all on function private.escalate_overdue_support_cases() from public,anon,authenticated;

create or replace function public.support_escalate_overdue_cases()
returns integer
language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null or not public.admin_check_platform_permission('support.manage') then
    raise exception 'Support manage permission required' using errcode='42501';
  end if;
  return private.escalate_overdue_support_cases();
end;
$$;
revoke all on function public.support_escalate_overdue_cases() from public,anon;
grant execute on function public.support_escalate_overdue_cases() to authenticated;

select cron.unschedule(jobid) from cron.job where jobname='maaref-support-sla-escalation';
select cron.schedule('maaref-support-sla-escalation','*/1 * * * *',
  'select private.escalate_overdue_support_cases();');
