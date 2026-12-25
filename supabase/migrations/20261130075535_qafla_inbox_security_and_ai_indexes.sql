do $$
begin
  if not exists (select 1 from pg_policies where schemaname='qafla' and tablename='channels' and policyname='qafla_channels_select') then
    create policy qafla_channels_select on qafla.channels for select to authenticated using (private.qafla_is_tenant_member(tenant_id));
  end if;
  if not exists (select 1 from pg_policies where schemaname='qafla' and tablename='channels' and policyname='qafla_channels_insert') then
    create policy qafla_channels_insert on qafla.channels for insert to authenticated with check (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager']));
  end if;
  if not exists (select 1 from pg_policies where schemaname='qafla' and tablename='channels' and policyname='qafla_channels_update') then
    create policy qafla_channels_update on qafla.channels for update to authenticated using (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager'])) with check (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager']));
  end if;
  if not exists (select 1 from pg_policies where schemaname='qafla' and tablename='channels' and policyname='qafla_channels_delete') then
    create policy qafla_channels_delete on qafla.channels for delete to authenticated using (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager']));
  end if;

  if not exists (select 1 from pg_policies where schemaname='qafla' and tablename='conversations' and policyname='qafla_conversations_select') then
    create policy qafla_conversations_select on qafla.conversations for select to authenticated using (private.qafla_is_tenant_member(tenant_id));
  end if;
  if not exists (select 1 from pg_policies where schemaname='qafla' and tablename='conversations' and policyname='qafla_conversations_insert') then
    create policy qafla_conversations_insert on qafla.conversations for insert to authenticated with check (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager','sales']));
  end if;
  if not exists (select 1 from pg_policies where schemaname='qafla' and tablename='conversations' and policyname='qafla_conversations_update') then
    create policy qafla_conversations_update on qafla.conversations for update to authenticated using (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager','sales'])) with check (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager','sales']));
  end if;
  if not exists (select 1 from pg_policies where schemaname='qafla' and tablename='conversations' and policyname='qafla_conversations_delete') then
    create policy qafla_conversations_delete on qafla.conversations for delete to authenticated using (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager']));
  end if;

  if not exists (select 1 from pg_policies where schemaname='qafla' and tablename='messages' and policyname='qafla_messages_select') then
    create policy qafla_messages_select on qafla.messages for select to authenticated using (private.qafla_is_tenant_member(tenant_id));
  end if;
  if not exists (select 1 from pg_policies where schemaname='qafla' and tablename='messages' and policyname='qafla_messages_insert') then
    create policy qafla_messages_insert on qafla.messages for insert to authenticated with check (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager','sales']));
  end if;
  if not exists (select 1 from pg_policies where schemaname='qafla' and tablename='messages' and policyname='qafla_messages_update') then
    create policy qafla_messages_update on qafla.messages for update to authenticated using (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager','sales'])) with check (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager','sales']));
  end if;
  if not exists (select 1 from pg_policies where schemaname='qafla' and tablename='messages' and policyname='qafla_messages_delete') then
    create policy qafla_messages_delete on qafla.messages for delete to authenticated using (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager']));
  end if;

  if not exists (select 1 from pg_policies where schemaname='qafla' and tablename='ai_action_log' and policyname='qafla_ai_action_log_insert') then
    create policy qafla_ai_action_log_insert on qafla.ai_action_log for insert to authenticated with check (private.qafla_has_tenant_role(tenant_id, array['owner','admin','manager','sales']));
  end if;
end $$;

create unique index if not exists qafla_messages_provider_message_unique
on qafla.messages (tenant_id, (metadata->>'provider'), (metadata->>'provider_message_id'))
where metadata ? 'provider_message_id' and metadata ? 'provider';

create index if not exists qafla_ai_agent_settings_updated_by_idx on qafla.ai_agent_settings(updated_by);
create index if not exists qafla_ai_approval_requested_by_idx on qafla.ai_approval_requests(requested_by);
create index if not exists qafla_ai_approval_reviewed_by_idx on qafla.ai_approval_requests(reviewed_by);
