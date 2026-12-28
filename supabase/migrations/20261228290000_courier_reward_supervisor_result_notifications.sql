-- Notify the assigned courier group supervisor once when evaluated reward results first appear.
create or replace function private.notify_courier_reward_results_ready()
returns trigger
language plpgsql
security definer
set search_path=''
as $$
declare
  v_group_name text;
  v_campaign_name text;
  v_supervisor uuid;
begin
  select g.name,c.name,g.supervisor_user_id
    into v_group_name,v_campaign_name,v_supervisor
  from public.courier_zone_groups g
  join public.courier_admin_reward_campaigns c on c.group_id=g.id
  where g.id=new.group_id and c.id=new.campaign_id;

  if v_supervisor is not null then
    perform private.queue_maaref_notification(
      v_supervisor,
      'courier_reward_results_ready:'||new.campaign_id::text||':'||v_supervisor::text,
      'delivery',
      'نتائج مكافآت مجموعتك جاهزة للمراجعة',
      'تم احتساب نتائج فترة '||coalesce(v_campaign_name,'المكافآت')||
        ' لمجموعة '||coalesce(v_group_name,'المندوبين')||
        '. افتح لوحة الترتيب لمراجعة المراكز والفئات والمكافآت المقترحة.',
      'courier.html#courier-campaigns',
      jsonb_build_object(
        'campaign_id',new.campaign_id,
        'group_id',new.group_id,
        'courier_user_id',new.courier_user_id,
        'tier',new.tier,
        'score',new.score,
        'reward_egp',new.reward_egp,
        'status','pending_review'
      )
    );
  end if;
  return new;
end;
$$;
revoke all on function private.notify_courier_reward_results_ready() from public,anon,authenticated;

drop trigger if exists courier_reward_results_ready_notification on public.courier_admin_reward_awards;
create trigger courier_reward_results_ready_notification
after insert on public.courier_admin_reward_awards
for each row execute function private.notify_courier_reward_results_ready();

comment on function private.notify_courier_reward_results_ready() is
  'Queues one deduplicated in-app/push notice to the assigned group supervisor when evaluated reward results first appear; does not modify shift assignments or group membership.';
