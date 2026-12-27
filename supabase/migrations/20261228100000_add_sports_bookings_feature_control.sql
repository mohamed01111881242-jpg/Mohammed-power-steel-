-- Register the sports-bookings sector as disabled by default.
-- Actual RPC/RLS enforcement is added only after every write path is reviewed.
insert into public.platform_feature_controls(feature_key, enabled, message)
values ('sports_bookings', false, 'حجوزات الملاعب متوقفة حتى اكتمال اختبارات التشغيل')
on conflict (feature_key) do nothing;
