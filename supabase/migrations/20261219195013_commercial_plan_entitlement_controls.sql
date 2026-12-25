-- Owner-managed plan entitlements used by licensed tenant operating units and modules.
-- Feature branch only; not applied to production.
begin;

create or replace function public.commercial_owner_set_plan_entitlement(
 p_plan_id uuid,p_entitlement_key text,p_entitlement_value jsonb
) returns void
language plpgsql security definer set search_path = ''
as $$
declare v_product_id uuid;
begin
 if not private.is_platform_admin() then
   raise exception 'platform owner permission required' using errcode='42501';
 end if;
 if p_plan_id is null or p_entitlement_key is null
    or p_entitlement_key !~ '^[a-z][a-z0-9_.-]{1,95}$'
    or p_entitlement_value is null then
   raise exception 'valid plan, entitlement key and JSON value are required' using errcode='22023';
 end if;
 select product_id into v_product_id from commercial.product_plans where id=p_plan_id for update;
 if v_product_id is null then raise exception 'plan not found' using errcode='22023'; end if;
 if p_entitlement_key in ('restaurants.max','delivery_companies.max','branches.max','staff.max') then
   if jsonb_typeof(p_entitlement_value)<>'number'
      or (p_entitlement_value #>> '{}')::numeric<0
      or (p_entitlement_value #>> '{}')::numeric>10000
      or trunc((p_entitlement_value #>> '{}')::numeric)<>(p_entitlement_value #>> '{}')::numeric then
     raise exception 'count entitlements must be whole numbers from 0 to 10000' using errcode='22023';
   end if;
 end if;
 insert into commercial.plan_entitlements(plan_id,entitlement_key,entitlement_value)
 values(p_plan_id,p_entitlement_key,p_entitlement_value)
 on conflict(plan_id,entitlement_key) do update
   set entitlement_value=excluded.entitlement_value;
 insert into commercial.audit_log(actor_user_id,action,entity_table,entity_id,metadata)
 values(auth.uid(),'plan_entitlement_set','product_plans',v_product_id,
   jsonb_build_object('plan_id',p_plan_id,'entitlement_key',p_entitlement_key,'entitlement_value',p_entitlement_value));
end;
$$;

create or replace function public.commercial_owner_plan_entitlements(p_plan_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_result jsonb;
begin
 if not private.is_platform_admin() then
   raise exception 'platform owner permission required' using errcode='42501';
 end if;
 if not exists(select 1 from commercial.product_plans where id=p_plan_id) then
   raise exception 'plan not found' using errcode='22023';
 end if;
 select coalesce(jsonb_agg(jsonb_build_object(
   'entitlement_key',entitlement_key,'entitlement_value',entitlement_value
 ) order by entitlement_key),'[]'::jsonb)
 into v_result from commercial.plan_entitlements where plan_id=p_plan_id;
 return v_result;
end;
$$;

revoke all on function public.commercial_owner_set_plan_entitlement(uuid,text,jsonb) from public,anon,authenticated;
revoke all on function public.commercial_owner_plan_entitlements(uuid) from public,anon,authenticated;
grant execute on function public.commercial_owner_set_plan_entitlement(uuid,text,jsonb) to authenticated;
grant execute on function public.commercial_owner_plan_entitlements(uuid) to authenticated;

commit;
