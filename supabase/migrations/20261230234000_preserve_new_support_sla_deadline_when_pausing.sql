-- Preserve the actual deadline being paused when an agent moves a case to a waiting state.
-- support_reply_case may set NEW.sla_due_at in the same UPDATE that changes status;
-- using OLD.sla_due_at silently discards that newly assigned response window.
create or replace function private.apply_support_case_sla_pause_resume()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_waiting boolean;
  v_was_waiting boolean;
  v_remaining integer;
  v_pause_seconds bigint;
begin
  v_waiting := new.status in ('waiting_requester','waiting_internal');
  v_was_waiting := old.status in ('waiting_requester','waiting_internal');
  new.sla_total_paused_seconds := coalesce(old.sla_total_paused_seconds,0);

  if v_waiting then
    if not v_was_waiting then
      v_remaining := case
        when new.sla_due_at is null then null
        else greatest(0,ceil(extract(epoch from (new.sla_due_at-now())))::integer)
      end;
      new.sla_remaining_seconds := v_remaining;
      new.sla_paused_at := now();
    else
      new.sla_remaining_seconds := old.sla_remaining_seconds;
      new.sla_paused_at := coalesce(old.sla_paused_at,now());
    end if;
    new.sla_due_at := null;
    return new;
  end if;

  if v_was_waiting then
    v_pause_seconds := case when old.sla_paused_at is null then 0
      else greatest(0,floor(extract(epoch from (now()-old.sla_paused_at)))::bigint) end;
    new.sla_total_paused_seconds := coalesce(old.sla_total_paused_seconds,0)+v_pause_seconds;

    if old.sla_remaining_seconds is not null then
      new.sla_due_at := now()+make_interval(secs=>old.sla_remaining_seconds);
    elsif new.status not in ('resolved','closed') then
      select p.response_minutes*60 into v_remaining
      from public.support_sla_policies p
      where p.priority=coalesce(new.priority,'normal');
      new.sla_due_at := now()+make_interval(secs=>coalesce(v_remaining,
        case coalesce(new.priority,'normal') when 'urgent' then 300 when 'high' then 900 when 'low' then 3600 else 1800 end));
    else
      new.sla_due_at := null;
    end if;
    new.sla_remaining_seconds := null;
    new.sla_paused_at := null;
  elsif new.status in ('resolved','closed') then
    new.sla_due_at := null;
    new.sla_remaining_seconds := null;
    new.sla_paused_at := null;
  end if;

  return new;
end;
$function$;

revoke all on function private.apply_support_case_sla_pause_resume()
  from public, anon, authenticated;
