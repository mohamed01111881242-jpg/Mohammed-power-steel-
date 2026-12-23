# Commercial Catalog & Licensing Foundation

Status: schema scaffold committed to the feature branch only; NOT applied to Supabase.
Migration: `supabase/migrations/20261217180000_commercial_catalog_licensing_foundation.sql`

## Scope

This migration creates a dedicated `commercial` schema. It does not repurpose `public.organizations` as the commercial tenant registry and does not touch the separate `qafla` schema. A business tenant may optionally map to an existing operational organization through an explicit nullable reference; that mapping does not transfer ownership or data.

## Initial entities

- `products`: owner-controlled catalog, stable product code, version and lifecycle status.
- `product_plans` and `plan_entitlements`: configurable pricing/terms and feature/limit definitions.
- `resellers`: reseller identity, contract and owner-selected collection mode.
- `reseller_product_grants`: product authorization, tenant quota, discount ceiling and validity.
- `business_tenants`: direct customers or reseller-created downstream businesses.
- `tenant_licenses`: product/plan license with immutable commercial snapshots represented at issuance.
- `license_entitlements`: resolved entitlement snapshot for a particular license.
- `audit_log`: append-only-by-design event destination populated by database triggers.

## Security posture in this scaffold

All tables have RLS enabled, and no permissive policies or API grants are created. This deliberately leaves the schema inaccessible to ordinary API roles until narrow owner/reseller/tenant authorization functions and policies are implemented and tested. The audit trigger function is not executable by API roles. No UI should treat this schema as operational yet.

Before enabling access, implement and test:
1. Owner authorization using the reviewed platform-admin mechanism, with explicit actor attribution.
2. Reseller scope derived from authenticated identity, never a client-provided reseller ID.
3. Tenant membership mapping and tenant isolation.
4. Product/plan eligibility and reseller grant/quota enforcement inside trusted database functions.
5. Collection-mode snapshots that remain unchanged for historical licenses and invoices.
6. Immutable license/entitlement and financial snapshots, with narrowly scoped update paths.
7. Audit-log protections against direct insert/update/delete by API roles and a safe event writer.

## Business rules represented

- Direct tenants have no reseller; reseller tenants must reference a reseller.
- A reseller grant is product-specific and carries a maximum downstream tenant count and discount ceiling.
- A license references a plan belonging to the same product.
- License terms retain price, currency, collection mode and contract snapshots.
- Product lifecycle states distinguish planned, in development, pilot, available and retired.

## Not included yet

This is a data-model foundation only. It does not yet provide provisioning RPCs, owner/reseller portals, invoicing, collection reconciliation, settlements, product storefront, or digital-menu runtime. No Supabase migration has been applied, and no production data or settings have been changed.


## Initial catalog entries (2026-12-17)

A separate seed migration adds owner-controlled catalog candidates for Maaref Core, Digital Menu, Maaref Ambassador, Qafla Integration, and Private Delivery Operations. None is seeded as `available`: Maaref Core and Digital Menu are marked `in_development`; the other optional entries are `planned`. Existing product rows are not overwritten by the seed migration.

Read-only validation queries are provided in `supabase/tests/commercial-foundation-readonly-checks.sql`. They should be run only after applying the migrations to an isolated development database. They verify RLS state, absence of direct API table grants, lifecycle states, tenant-origin constraints, plan/product consistency, and the audit guard trigger. They have not yet been executed against a database.


## Product-specific catalog: Maaref Medical (2026-12-20)

The approved initial product specification is `docs/maaref-medical-product-implementation-and-test-spec.md`. It defines product code `maaref_medical` and 20 independently licensable feature keys: `branches_departments`, `doctors_specialties`, `rooms_devices`, `work_schedules`, `appointments`, `waiting_list`, `check_in`, `notifications`, `labs_tests`, `radiology`, `home_visits`, `referrals`, `pricing_packages`, `insurance`, `billing_collection`, `analytics`, `family_booking`, `smart_assistant`, `patient_portal`, and `service_reviews`.

Feature states are `active`, `deferred`, `pilot`, `not_included`, and `suspended`; server-side entitlement checks are mandatory. The selected 20 features are in the initial scope. No deferred features were specified by the owner, so none is marked deferred by default. Clinical records, diagnoses, prescriptions, lab results, and imaging reports are explicitly out of scope. This is a specification only; no medical schema or migration has been applied.


## معارف الطبي — الصيدليات والروشتات
خمس ميزات مستقلة قابلة للترخيص: `prescription_intake`, `pharmacy_network`, `pharmacy_catalog_inventory`, `prescription_fulfillment`, `consolidated_delivery`. تدعم طلبًا دوائيًا مستقلًا، تعبئة جزئية، توجيه النواقص فقط، منع التكرار، موافقة العميل على السعر والتقسيم، ومهمة مندوب واحدة متعددة نقاط الاستلام. يلزم تحقق قانوني وصيدلاني مصري قبل الإنتاج؛ التفاصيل والاختبارات في مواصفات المنتج الطبي.

## منتج معارف للصالونات والسبا
المنتج المستقل `maaref_salon` مخصص لصالونات الحلاقة والتجميل والسبا ومراكز العناية، وقابل للتأجير للشركات المباشرة أو عبر موزع. مفاتيح الميزات المستقلة:
- `salon_branches`: الفروع وساعات العمل ومناطق الخدمة.
- `salon_services_catalog`: الخدمات والمدد والأسعار والباقات.
- `salon_staff_profiles`: الموظفون والمهارات والتخصصات.
- `salon_staff_schedules`: الورديات والإجازات والاستثناءات.
- `salon_resources`: الكراسي والغرف والأجهزة والسعة.
- `salon_booking_engine`: حجز الخدمة والموظف والوقت.
- `salon_waitlist`: قائمة الانتظار والمواعيد الشاغرة.
- `salon_walkins_queue`: استقبال دون حجز وتنظيم الدور.
- `salon_customer_profiles`: ملفات العملاء والتفضيلات ببيانات محدودة وموافقة.
- `salon_packages_memberships`: الباقات والعضويات والرصيد والصلاحية.
- `salon_promotions`: العروض والكوبونات.
- `salon_deposits_cancellation`: العربون وسياسات التأخير والإلغاء وعدم الحضور.
- `salon_pos_invoices`: الفواتير والتحصيل والإيصالات.
- `salon_notifications`: تأكيد وتذكير وتغيير وإلغاء.
- `salon_reviews`: تقييم بعد إتمام الخدمة.
- `salon_analytics`: الإشغال والإيرادات وإنتاجية الموظفين وإعادة الحجز.
- `salon_customer_portal`: حجوزات العميل وباقاته وإيصالاته.
- `salon_multi_branch_reporting`: تقارير متعددة الفروع بصلاحيات معزولة.

الأدوار: مالك الصالون، مدير الفرع، موظف الاستقبال، مقدم الخدمة، المحاسب، والدعم المحدود. يجب منع تضارب حجز الموظف أو المورد بقفل ذري، وإضافة وقت تجهيز/تنظيف بين المواعيد، وتثبيت نسخة السعر في المعاملة. حالات الميزات `active`, `deferred`, `pilot`, `not_included`, `suspended` والتحقق خادمي إلزامي. هذا تعريف كتالوج ومواصفات وليس محركًا خلفيًا منفذًا.
