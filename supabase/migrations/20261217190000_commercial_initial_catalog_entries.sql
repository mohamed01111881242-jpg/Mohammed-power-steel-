-- Initial owner-controlled catalog entries. No item is marked available.
-- This migration is for the feature branch and is not applied to any database.
begin;

insert into commercial.products
  (code, name, description, product_kind, lifecycle_status, owner_controlled, version)
values
  ('maaref_core', 'منصة معارف الأساسية', 'المنصة الأم متعددة القطاعات؛ حالة الإتاحة تحتاج اعتماد إصدار واختبارات.', 'platform', 'in_development', true, '1.0.0'),
  ('digital_menu', 'المنيو الإلكتروني', 'منيو مستقل للمطاعم مع QR والفروع وإدارة الأصناف.', 'standalone', 'in_development', true, '1.0.0'),
  ('maaref_ambassador', 'سفير معارف', 'إحالات وسفراء وحملات نمو ومكافآت.', 'module', 'planned', true, '1.0.0'),
  ('qafla_integration', 'تكامل قفلة', 'منتج/تكامل منفصل مع بقاء البيانات والصلاحيات مستقلة.', 'integration', 'planned', true, '1.0.0'),
  ('private_delivery_ops', 'أنظمة تشغيل شركات التوصيل', 'إدارة تشغيل وتغطية وجداول ومندوبي شركات التوصيل.', 'module', 'planned', true, '1.0.0')
on conflict (code) do nothing;

commit;
