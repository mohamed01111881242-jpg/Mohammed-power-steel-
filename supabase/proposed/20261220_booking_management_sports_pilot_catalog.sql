-- PROPOSED ONLY — NOT APPLIED TO SUPABASE.
-- Review this migration and obtain explicit approval before applying it.
-- Seeds the owner-controlled shared booking product and a zero-price,
-- 30-day sports pilot plan. It creates no tenant, branch, facility or user.
begin;

insert into commercial.products
  (code, name, description, product_kind, lifecycle_status, owner_controlled, version)
values
  ('booking_management',
   'نظام معارف للحجوزات وإدارة المواعيد',
   'محرك حجوزات موحد بقوالب أنشطة مستقلة؛ يشمل قالب الملاعب الرياضية التجريبي.',
   'standalone',
   'pilot',
   true,
   '1.0.0')
on conflict (code) do nothing;

insert into commercial.product_plans
  (product_id, code, name, currency, price, billing_period, is_active, terms_snapshot)
select
  p.id,
  'sports_pilot_30d',
  'تجربة شركة الملاعب — 30 يومًا',
  'EGP',
  0,
  'custom',
  true,
  jsonb_build_object(
    'pilot', true,
    'duration_days', 30,
    'template', 'sports',
    'public_booking_enabled', false,
    'payment_gateway_enabled', false,
    'real_push_enabled', false,
    'manual_payment_ledger_only', true,
    'requires_owner_review_before_activation', true
  )
from commercial.products p
where p.code = 'booking_management'
  and p.lifecycle_status in ('pilot','available')
  and not exists (
    select 1 from commercial.product_plans pp
    where pp.product_id = p.id and pp.code = 'sports_pilot_30d'
  );

-- Limits and capabilities for the controlled pilot.
-- Public booking, multi-branch, open teams and external pushes stay disabled.
with target_plan as (
  select pp.id
  from commercial.product_plans pp
  join commercial.products p on p.id = pp.product_id
  where p.code = 'booking_management'
    and pp.code = 'sports_pilot_30d'
)
insert into commercial.plan_entitlements (plan_id, entitlement_key, entitlement_value)
select target_plan.id, e.entitlement_key, e.entitlement_value
from target_plan
cross join (values
  ('booking.template.sports', 'true'::jsonb),
  ('booking.branches.max', '1'::jsonb),
  ('booking.resources.max', '2'::jsonb),
  ('booking.staff.max', '8'::jsonb),
  ('booking.monthly_bookings.max', '100'::jsonb),
  ('booking.public_page.enabled', 'false'::jsonb),
  ('booking.multibranch.enabled', 'false'::jsonb),
  ('booking.recurring.enabled', 'false'::jsonb),
  ('booking.packages.enabled', 'false'::jsonb),
  ('booking.deposits.enabled', 'false'::jsonb),
  ('booking.advanced_pricing.enabled', 'true'::jsonb),
  ('booking.reminders.enabled', 'false'::jsonb),
  ('booking.reports.advanced', 'false'::jsonb),
  ('booking.sports.open_teams.enabled', 'false'::jsonb),
  ('booking.sports.public_discovery.enabled', 'false'::jsonb),
  ('booking.sports.captain_approval.enabled', 'false'::jsonb),
  ('booking.sports.instant_join.enabled', 'false'::jsonb)
) as e(entitlement_key, entitlement_value)
where not exists (
  select 1
  from commercial.plan_entitlements existing
  where existing.plan_id = target_plan.id
    and existing.entitlement_key = e.entitlement_key
);

commit;
