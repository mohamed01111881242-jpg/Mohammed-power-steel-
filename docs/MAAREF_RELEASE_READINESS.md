# معارف — بوابة التسليم والجاهزية الشاملة

آخر تحديث: 2026-12-29
الحالة العامة: **قيد التطوير والاختبار؛ غير معتمد للإطلاق الإنتاجي بعد**.

هذا المستند يجمع ما ثبت في المستودع وقاعدة الإنتاج، ويفصل بين واجهات العرض والاختبارات الوهمية وبين التشغيل الحقيقي.

## ما تم بناؤه أو اختباره

| المجال | الموجود | ما يثبته الاختبار الحالي |
|---|---|---|
| مركز الحجوزات | صفحة اكتشاف العميل ولوحة متابعة الإدارة | Playwright على معاينة ثابتة وSupabase mock؛ اختبار الدخول والخروج وعزل فشل المصادر وفشل CDN |
| إدارة الباص | إدارة الخطوط والمحطات والأسعار ومؤشر جاهزية مفصل | اختبارات متصفح لمحطات وأسعار وربط الذهاب/العودة والخط المستقل |
| المندوب المؤقت | حجوزات واعتراضات وتسويات ودوال RPC قائمة | فحص تعريفات SQL وACL فقط؛ لا يوجد حتى الآن اختبار أدوار بعد الإصلاح |
| الملاعب | وحدة تطوير منفصلة في PR #75 | اختبارات معزولة سابقة؛ لا دفع/إشعار حقيقي أو APK أو رحلة إنتاجية |
| الصالونات | تصميم MVP ونموذج بيانات مقترح | توثيق فقط؛ لا جداول أو RPC أو واجهة حجز إنتاجية |
| التعليم | مؤجل حسب قرار مالك المنتج | لا يعاد تفعيله قبل طلب جديد |
| الأمن | مراجعة دوال SECURITY DEFINER وRLS وpg_net | قراءة تعريفات وصلاحيات وإعدادات؛ ليست مراجعة اختراق شاملة |

## الموانع التي تمنع الإطلاق

### P0 — صلاحيات حجوزات المندوب المؤقت
- الدوال الثلاث في قاعدة الإنتاج لا تزال تستخدم بريد JWT ثابتًا؛ لم يتغير الإنتاج.
- أضيفت migration مقترحة `20261229150000_secure_temp_courier_admin_permissions.sql` إلى PR #57: تفصل `couriers.read` و`safety.read` و`safety.manage`، وتشترط `finance.manage` فقط عند تعديل تسوية فعلية، مع قفل سجلات التسوية بترتيب ثابت قبل التحقق المالي.
- أضيف اختبار SQL بنيوي وتشغيلي لحساب دعم مفوض، ويختبر رفض القرار الفارغ ورفض تعديل التسوية دون الصلاحية المالية.
- فشل أول replay على اختلاف stub مؤقت في CI عن توقيع الدالة المستضاف؛ تم تحديث stub ليطابق توقيع الإنتاج. تشغيل replay التالي تجاوز مرحلة تطبيق migrations ونجح فيها، لكنه ما زال يكمل بقية خطوات CI قبل نتيجة نهائية للاختبار المخصص.
- عقد الإصلاح: `docs/TEMP_COURIER_ADMIN_PERMISSION_REMEDIATION.md` في PR #57.
- لا تعتمد الإصلاح للإنتاج قبل اكتمال CI ومراجعة advisors وموافقة مستقلة على النشر.

### P0 — الباص والبيانات التشغيلية
- خط «الحي 16» (ذهاب) غير نشط بمحطة واحدة، ولا توجد أسعار مقاطع أو ربط اتجاه.
- خط «العبور الجديدة _الشباب» (عودة) نشط بثلاث محطات وثلاث أسعار، وله رحلة حالتها `open`؛ لم يتم تغيير بياناته.
- الرحلة المفتوحة تمنع تعديل إعدادات الخط النشط حتى يتم إغلاقها من مسار التشغيل المخول.
- بعد الإغلاق: مراجعة محطات الذهاب والأسعار ومجموعة الخط، ثم ربط الاتجاهين من لوحة الإدارة. لا نخترع بيانات.
- التفاصيل: `docs/BUS_BOOKINGS_COMPLETION_PLAN.md`.

### P0 — سلسلة migrations وتوافق الفروع
- PR #78 مفتوح Draft وغير مدمج.
- آخر تشغيل لسلسلة migrations على PostgreSQL مؤقتة كان `cancelled`، ولم تُرجع واجهة GitHub jobs لهذا التشغيل؛ لا تعتبر السلسلة مجتازة.
- فرع PR #80 مبني على PR #78. لا تعيد تأسيس أو دمج الفروع تلقائيًا؛ افحص commits المتباينة وحل أي تعارض ثم أعد تشغيل CI.
- لا تعتمد على `mergeable=true` وحدها لإثبات صحة migration chain.

### P1 — المصادقة والأمان
- حماية كلمات المرور المسربة غير مفعلة؛ يجب تفعيلها من Auth settings ثم اختبار التسجيل وتغيير كلمة المرور.
- تأكيد أن مخطط `net` غير مدرج في PostgREST Exposed schemas. لا تحذف `pg_net` ولا تعدل grants عشوائيًا لأن cron إشعارات كل دقيقة يستخدمه.
- مراجعة سلوكية موجهة للدوال الإدارية والمالية عالية الأثر، لا مجرد عدّ تحذيرات Advisor.
- تقارير: `docs/PRODUCTION_SECURITY_GATES.md` و`docs/PG_NET_SECURITY_REVIEW.md`.

### P1 — اختبار رحلة فعلية
يلزم حسابات منفصلة وبيانات اختبار معتمدة للأدوار، ثم تنفيذ الرحلة كاملة:
1. عميل ينشئ حجزًا.
2. مقدم خدمة/سائق يقبل ويحدث الحالة.
3. الإدارة/الدعم يرى الحالة ضمن صلاحياته فقط.
4. إشعار داخل التطبيق وPush حقيقي، ثم اختبار صوت بالخلفية على Android.
5. اختبار انقطاع الشبكة وانتهاء الجلسة وتكرار الطلبات.
6. اختبار الاعتراض والتسوية من حساب مفوض ماليًا فقط.

لا يوجد دليل بعد على نجاح هذه الرحلة بحسابات وأجهزة حقيقية.

### P2 — الصالونات والملاعب
- الصالونات: لا تبدأ migrations قبل اعتماد افتراضات MVP وسياسة تأكيد/إلغاء الحجز.
- الملاعب: PR #75 يحتاج مراجعة ودمج مستقل بعد استكمال أدلة الإشعار والدفع والجهاز الحقيقي. لا تفعّل الروابط من المركز قبل ذلك.

## معايير التسليم النهائي

لا يُعلن «جاهز للإنتاج» إلا بعد:
- دمج الفروع بعد مراجعة diffs وتوافق main.
- نجاح كامل لسلسلة migrations على قاعدة مؤقتة نظيفة، ثم مراجعة migration plan.
- عدم وجود صلاحيات RPC غير مقصودة أو ثغرات RLS مؤكدة.
- نجاح Playwright لكل الواجهات المتأثرة.
- نجاح رحلة E2E بحسابات أدوار حقيقية معزولة.
- نجاح Push/Realtime والصوت بالخلفية على جهاز Android فعلي.
- مراجعة سجلات الأخطاء والـwebhooks والـcron بعد اختبار التشغيل.
- موافقة مالك المنتج على بيانات الباص والسياسات التجارية التي لم تُحسم.

## حدود ما نُفذ في هذه الجولة

- تم تعديل لوحة الحجوزات لتفشل بأمان عند تعذر تحميل Supabase JS.
- أضيف اختبار Playwright لفشل CDN، ونجح على Push وPull Request.
- تم إنشاء migration مقترحة واختبار SQL لصلاحيات المندوب في PR #57، مع إصلاح stub الاختبار المؤقت. لم تطبق migration على الإنتاج.
- لم يتم تغيير قاعدة الإنتاج أو دمج أي PR أو نشر أي خدمة.

## تحديث أدلة CI — 2026-12-29

- PR #57: نجحت سلسلة إعادة تشغيل قاعدة البيانات المؤقتة في run `52534150356` على commit `2e3126ee4e17162d13a75e567721b1c39481512e`، بما في ذلك إعادة تشغيل 229 migration و47 disposable bootstrap، وفحص تذكيرات التسوية، واختبار صلاحيات موظفي الدعم، واختبار دورة حياة الدعم. ثم نجحت إعادة السلسلة على أحدث head `52c2f806ad669fc6c093c6483001d982e4f3eb95` في run `52534869433`؛ اكتملت جميع خطوات إعادة تشغيل migrations والفحوصات على PostgreSQL مؤقتة.
- PR #57: نجح JavaScript/static validation وCloudflare dry-run وPlaywright login-first على أحدث head `52c2f806ad669fc6c093c6483001d982e4f3eb95` (runs `52534869431`, `52534869482`, `52534869817`). هذه اختبارات CI، وCloudflare dry-run لا ينشر.
- PR #57: على head الأحدث `55e34b4149eb28061a48ddda68786e1bed50d5ce` نجحت اختبارات JavaScript وCloudflare وPlaywright login-first في runs `52537777374`, `52537777513`, `52537777406`. سلسلة migrations المؤقتة `52537630159` نجحت في تطبيق الترحيلات، وكانت لا تزال عند تثبيت Chromium وقت آخر فحص؛ أما التشغيل الأحدث `52537777368` فكان في الانتظار. لا توجد نتيجة نهائية بعد لاختبار صلاحيات المندوب على أحدث head.
- PR #75: نجحت سلسلة sports bookings المعزولة وسلسلة migrations المؤقتة وJavaScript وCloudflare في runs `52523878137`, `52523878149`, `52523878144`, `52523878151`. لا يوجد دفع أو إشعار خارجي أو APK أو نشر.
- PR #78: اختبارات JavaScript وCloudflare وbrowser preview السابقة ناجحة؛ تشغيل سلسلة migrations `52425097105` كان `cancelled`، لذلك لا توجد نتيجة ناجحة لسلسلة هذا الفرع.
- PR #80: اختبارات مركز الحجوزات والباص وفشل CDN نجحت في Push `52533658454` وPull Request `52533669258` على commit الاختبار `056675376841c7d1805d8de2e3e677ac134b8ccf`. التعديلات بعده في هذا الفرع كانت توثيقية فقط.
- PRs #57 و#75 و#78 و#80 مفتوحة Draft، وGitHub أظهر `mergeable=true` عند آخر فحص. لا يوجد دمج أو نشر.



- PR #80: بعد آخر تحديث توثيقي، نجح اختبار قبول المتصفح لمركز الحجوزات على head الحالي `c31fd02610b72283d73a99b79d72bd96838b287b` في run `52535165148`. هذا اختبار browser preview، وليس رحلة مستخدم متصلة بقاعدة الإنتاج أو اختبار Android حقيقي.

## فحص مفاتيح تشغيل الإنتاج — قراءة فقط

تم فحص `public.platform_feature_controls` مباشرة:

- `bus_service`: مفعّل حاليًا، لكن مؤشر جاهزية المسارات يظل المرجع التشغيلي؛ يوجد خط عودة نشط ناقصه ربط الذهاب، وخط الذهاب غير مكتمل. لم أوقف الخدمة أو أغيّر البيانات لأن ذلك قد يؤثر على مستخدمين قائمين.
- `city_requests`, `delivery_orders`, `marketplace_requests`: مفعّلة.
- `maintenance_mode`: غير مفعّل.
- لا يوجد سجل `sports_bookings` في جدول الإنتاج الحالي؛ PR #75 يتضمن migrations للتحكم بالميزة، لكنها لم تُدمج ولم تُنشر. لذلك لا نفترض أن التحكم الرياضي موجود في الإنتاج.
- لا يوجد مفتاح صالونات منشور؛ الصالونات تظل غير قابلة للحجز.

هذه قراءة لحالة المفاتيح فقط، وليست فحصًا لتوافر كل رحلة أو طلب أو مقدم خدمة.


## Updated validation evidence — 2026-12-29

- PR #57 head `b5b14912194ffd9c26e0dba1cf0c45b877ea6437`: full disposable PostgreSQL migration replay passed in run [52539148163](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52539148163). The run replayed the 230 main-plus-promotion migrations and 47 disposable bootstraps, and the dedicated temporary-courier admin permission runtime test passed, including delegated access boundaries and rollback checks. Owner login-first Playwright passed on the same head in run [52539147966](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52539147966); JavaScript and Cloudflare static checks passed in runs `52539147932` and `52539147948`.
- PR #80 current head `67be7ceddd52de1e616f3a2328ab89826767df00`: bookings-hub browser acceptance passed in run [52538353971](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52538353971). This remains a static preview/browser acceptance test, not a production-backed user journey.
- The successful PR #57 checks validate proposed code and disposable database behavior only. The migration remains unmerged and unapplied to production; there has been no production permission grant, feature activation, merge, or deployment.


## Security recheck and current release blockers — 2026-12-29

- The latest read-only production Security Advisor snapshot is recorded in `docs/PRODUCTION_SECURITY_GATES.md`. It still reports 303 authenticated-executable `SECURITY DEFINER` functions, one intentionally public storefront RPC, `pg_net` in `public`, and leaked-password protection disabled. The 303 warnings are not individually proven vulnerabilities; the temporary-courier trio is the specific known permission-boundary remediation tracked by PR #57.
- PR #57's proposed fix passed the full disposable migration replay and the dedicated runtime permission test on head `b5b14912194ffd9c26e0dba1cf0c45b877ea6437` (run `52539148163`), and the owner login-first Playwright gate passed (run `52539147966`). Documentation-only commits afterward triggered another full-chain run on head `12bd71397d23026ca7530e14d462b9f4e41e6581`; that run must finish before claiming the latest PR #57 head has all gates green.
- The production RPC definitions remain unchanged and still use the legacy fixed-email gate. Do not treat the PR result as production remediation until a reviewed merge and separately approved production migration/application step.
- RLS Advisor's 73 no-policy findings were cross-checked against table grants: 46 such tables are in `public` and none had direct `anon`/`authenticated` SELECT or INSERT grants; 26 `commercial` tables had no client grants and the schema had no client USAGE. No broad policies were added.
- Performance Advisor currently lists 170 unindexed foreign keys, 114 unused indexes, one table without a primary key, and 24 multiple-permissive-policy warnings. These require workload-aware prioritization, not blanket schema changes.
- `net` exposure through PostgREST remains unconfirmed because the project setting was not returned by the connected metadata query. Verify Dashboard → API → Exposed schemas; preserve the active notification cron and do not relocate/drop `pg_net` or change grants before impact review.
- No production data, settings, grants, RLS policies, extensions, cron jobs, or feature controls were changed. PRs remain unmerged and no deployment was made.

## Combined PR #78 + PR #79 + PR #57 integration review — 2026-12-29

- A disposable integration branch was assembled in migration order: PR #78 (bookings hub) → PR #79 (support department/supervisor controls) → PR #57 (delegated platform support, settlement reminders, temporary-courier permission remediation). The temporary integration PR is #84; it is not a delivery PR and must never be merged.
- Combined replay run https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52546436502 successfully replayed the migrations on disposable Supabase PostgreSQL. Its canonical migration count was **233**, plus **47** disposable CI bootstraps (**280 total**). The expected-count assertion was corrected only on the temporary integration branch to account for the three additional PR #79 migrations; no production migration history was altered.
- In that run, these steps passed before the lifecycle regression step: global provider settlement reminder checks; reminder JS/static security checks; atomic restaurant checkout candidate application and fail-closed client test; disposable Auth signup/login, courier invitation and tenant-isolation integration; migration-count assertion; fail-closed platform feature controls; membership role/identity escalation guards; delegated platform support permissions; and temporary-courier admin permission boundaries.
- The first combined support-ticket lifecycle regression exposed a **test expectation mismatch**, not a migration failure: the older test expected an assigned agent to transfer tickets and change status/add internal notes, while PR #79 intentionally reserves transfer, internal notes, and status controls for supervisors. The failing evidence is recorded in run https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52546436502.
- The disposable integration test was updated to detect whether supervisor-only controls are present and assert the appropriate behavior in both legacy and stricter schemas. The same test update was mirrored to PR #57 so its standalone and combined migration contexts can share the regression contract. **A successful rerun of the full combined migration workflow after this test adjustment is still outstanding**; do not mark the combined release gate green until that rerun succeeds.
- Other checks on the combined integration head passed: JavaScript, Cloudflare static build, bookings-hub browser preview, owner login-first Playwright, support department access, and temporary-courier owner guard. These do not replace the outstanding full migration/lifecycle rerun.
- PR #81 latest-head checks remain successful: JS, Cloudflare, shared-module guard, and full disposable migration replay (run 52542592766). This does not prove real push/audio notifications, Android device behavior, or live production bookings.
- No PR was merged into main; no production migration, Auth setting, data, grants, policy, extension, cron job, or feature flag was changed. Temporary integration PRs #82 and #83 only merged into the disposable integration branch; PR #85 was closed without merging. PR #84 remains a test-only PR.

## Remaining release gates after combined integration review

1. Complete and record a successful full combined replay with the supervisor-aware support lifecycle regression.
2. Enable Leaked Password Protection in Supabase Dashboard → Auth settings, then verify signup and password-change behavior with test accounts.
3. Confirm net is not listed in Supabase Dashboard → API → Exposed schemas. Do not move pg_net or alter grants/cron until that check and notification dependency review are complete.
4. Run real role-separated end-to-end journeys and Android device notification/audio tests; static browser preview is not a substitute.
5. Keep sports and salon bookings disabled until their complete server-side flows and tests are accepted; no production feature activation is implied by these PRs.


## Follow-up verification — 2026-12-29 17:15 Cairo

- Latest PR #84 head checked: `96fecc7b521bbd74d60230186bed141f88ca254b`. It remains open, draft, and mergeable. The PR-level JS, Cloudflare static build, bookings-hub browser preview, owner login-first, support-department access, and temporary-courier owner-guard checks all report success.
- The push-triggered attempt for the full migration replay on that same integration head is run **52547941481**. GitHub reports failure, but its Jobs endpoint returns zero jobs; therefore it provides no SQL replay or lifecycle evidence. Do not treat it as a failed migration, nor as a successful test. A new workflow dispatch or a properly triggered push replay is still required.
- Current production Supabase read-only check: project `al-maaref-platform` is `ACTIVE_HEALTHY`, PostgreSQL 17.12; migration history contains 417 entries and the latest remains `20261227232834 fail_closed_platform_feature_controls`. None of the PR #57/#79/#78 candidate migrations have been applied to production.
- Current warning-level advisor summary: one intentional public SECURITY DEFINER storefront function; leaked-password protection disabled; 303 authenticated-callable SECURITY DEFINER functions requiring function-by-function authorization review (not 303 confirmed vulnerabilities); `pg_net` in public schema; and 24 multiple-permissive-policy performance findings. Do not bulk-revoke or rewrite policies based on lint counts.
- Read-only scheduler check found seven active cron jobs, including notification dispatch every minute, courier monitoring/start reminders, free-courier dispatch, bus expiry dispatch, delivery expiry dispatch, and support SLA escalation. The notification dispatcher has 360 retained HTTP responses. No cron jobs or extension settings were changed.
- `current_setting('pgrst.db_schemas', true)` returned NULL; this does **not** prove whether `net` is exposed through the Supabase API configuration. Dashboard → API → Exposed schemas still requires an owner-side visual check.
- Leaked Password Protection remains disabled in the latest advisor result. The connected Supabase tools do not expose a supported Auth password-security setting update in this session; do not claim it was enabled or attempt an unrelated database workaround.
- No production data, migrations, grants, policies, extensions, Auth settings, feature controls, or cron jobs were changed. The remaining blockers are the combined replay execution, two dashboard checks, and real device/role-separated acceptance.


## Supabase Free-plan constraint — password breach protection

- Organization `al-maaref-platform` is confirmed on the **Free** plan. Current Supabase documentation states that built-in Leaked Password Protection is available on Pro and above: https://supabase.com/docs/guides/auth/password-security.
- This is therefore a plan limitation, not a missed configuration step. Do not upgrade or incur cost without explicit approval. Keep the advisor warning documented; use the available Auth password minimum-length/complexity settings where supported, and revisit breached-password checks only if the plan changes.


## Successful standalone replay after support lifecycle regression correction — 2026-12-29

- PR #57 head `279ec5d5ed75bcc29142413572a4da016de1418f` now has a successful full disposable migration workflow: [run 52550305188](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52550305188).
- The replay and all 47 disposable bootstrap steps passed. The run passed global settlement reminders, reminder static checks, atomic checkout fail-closed checks, disposable Auth and tenant-isolation tests, platform feature controls, membership escalation guards, delegated support permissions, temporary-courier permissions, and the corrected unified support-ticket lifecycle regression.
- Restaurant delivery partner permission/tenant isolation, three-minute SLA and scheduler checks, 10 rounds of concurrent partner responses, and simultaneous acceptance with exactly one winner all passed. Disposable Supabase was stopped successfully after the tests.
- The PR #57 support lifecycle regression now counts pre-existing public/system messages and checks only the expected new public replies. This avoids a brittle fixed total when a migration generation adds an opening message.
- PR #80's latest documentation-only head `0b8ebb56bcdabc4ecafac7adfea5157ec5bc8f50` passed its bookings-hub browser-preview acceptance run [52550564341](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52550564341).
- **Scope boundary:** this is a successful standalone PR #57 branch replay, not yet the final combined PR #78 + PR #79 + PR #57 replay. The disposable integration branch's push-triggered workflow attempt returned failure with zero jobs; a proper full workflow dispatch/replay on that exact combined branch remains required before closing the combined integration gate.


## تصحيح حالة الجاهزية — تحديث 2026-12-29 بعد مراجعة GitHub Actions

هذا القسم أحدث من ملاحظات CI الأقدم أعلاه، ويُقرأ باعتباره الحالة المرجعية لهذه الجولة:

- **PR #57 منفردًا:** اجتاز إعادة تشغيل الترحيلات والاختبارات على PostgreSQL مؤقت في run `52550305188`، على commit `279ec5d5ed75bcc29142413572a4da016de1418f`. لا يثبت ذلك نجاح السلسلة المجمعة.
- **PR #84 — السلسلة المجمعة #78 + #79 + #57:** أحدث head مفحوص هو `28e211950d83f6b6383aaad356d99df3210c341e`. اجتازت فحوص JavaScript وCloudflare وPlaywright login-first ومركز الحجوزات ومتطلبات وصول أقسام الدعم وحارس إدارة المندوب المؤقت. لم نحصل على إعادة تشغيل مكتملة لسلسلة PostgreSQL المجمعة بعد تعديل اختبار دورة الدعم.
- تشغيلان push للـworkflow المخصص على head نفسه (`52551096664` و`52550313996`) انتهيا دون jobs؛ واجهة GitHub أعادت `total_count=0`. لذلك لا توجد سجلات تنفيذ يمكن أن تثبت نجاح أو فشل replay في هذين التشغيلين. لا ننسب لهما سببًا غير مثبت.
- تشغيل replay سابق على commit `276316327b379d735b3d92a69f2b541e6c4acbb0` طبّق جميع الترحيلات ونجح في اختبارات العدّ والصلاحيات حتى اختبار دورة حياة الدعم؛ توقف عند اختبار lifecycle الذي كان لا يزال يتوقع نقل التذكرة من موظف عادي رغم أن سياسة PR #79 تجعل النقل للمشرف فقط. عُدّل الاختبار لاحقًا، لكن ذلك يحتاج replay مجمعًا جديدًا لإثباته.
- **PR #80:** اختبار المتصفح على head `5a9cc513b500eed8c167a0a073d77463227e5959` نجح في run `52551029817`، بما يشمل تثبيت Chromium وتشغيل المعاينة واختبارات المتصفح ذات Supabase mock. هذا لا يثبت اتصالًا بحسابات حقيقية أو قاعدة الإنتاج.
- PR #80 مبني على PR #78 (وليس main مباشرة)؛ لذلك يجب الحفاظ على ترتيب الاعتماد ومراجعة السلسلة كاملة قبل أي دمج.
- لا تزال بيانات خط الذهاب «الحي 16» ناقصة، وخط العودة عليه رحلة مفتوحة بحسب آخر قراءة موثقة. لا تُعدّل المحطات أو الأسعار أو ربط الاتجاهين قبل انتهاء الرحلة وتأكيد بيانات التشغيل من المالك.
- الصالونات ما زالت تصميمًا وتوثيقًا فقط؛ لا migration ولا حجز فعلي. لا تُحوّل افتراضات MVP إلى سياسات إنتاج قبل اعتمادها.

**قرار الجاهزية:** المنصة غير معتمدة للإطلاق الإنتاجي. لا دمج، ولا نشر، ولا تغيير على Supabase الإنتاجي ضمن هذه الجولة. البوابة التالية هي تشغيل replay مجمع حقيقي على PostgreSQL مؤقت بعد تعديل اختبار lifecycle، ثم إعادة مراجعة الفروع التابعة.


### متابعة الوحدات الأخرى — نتائج CI بعد مراجعة الفروع المفتوحة

- **PR #75 — أساس حجوزات الملاعب المعزول:** نجحت سلسلة PostgreSQL المؤقتة الخاصة بالملاعب `52523878137`، والتحقق من JavaScript `52523878149`، وبناء Cloudflare `52523878144`، وسلسلة migrations العامة المؤقتة `52523878151`. هذه نتائج CI للفرع؛ لا تثبت تفعيل الحجز أو الدفع أو الإشعارات على الإنتاج.
- **PR #81 — فصل وحدة المندوب المؤقت عن حجوزات الملاعب:** نجح حارس المصدر الموحد للمندوب `52542592762`، وسلسلة migrations المؤقتة `52542592766`، وJavaScript `52542592772`، وCloudflare `52542593008`. لا يعني ذلك أن الوحدة مفعلة للمستخدمين.
- **PR #79 — صلاحيات أقسام الدعم:** نجح اختبار الوصول للأقسام على PostgreSQL مؤقت `52494364845`، ونجح اختبار حارس إدارة المندوب المؤقت `52494364834`.
- **PR #78 — مركز الحجوزات:** نجح JavaScript وCloudflare واختبار المتصفح، لكن سلسلة migrations `52425097105` انتهت `cancelled`؛ لذلك لا تُحسب ناجحة.
- **PR #57 — لوحة المالك وصلاحيات المندوب:** أحدث replay منفرد ظاهر على head `279ec5d5ed75bcc29142413572a4da016de1418f` نجح في سلسلة PostgreSQL المؤقتة `52550318497`، وPlaywright `52550318573`، وJavaScript `52550318507`، وCloudflare `52550318449`.

هذه الفروع كلها ما زالت Draft ومفتوحة وقت المراجعة. لا تدمجها دفعة واحدة: PR #80 يعتمد على #78، وPR #77 يعتمد على أساس الملاعب #75، كما أن اختبار #84 المجمع ما زال بوابة مستقلة لا بد من اجتيازها.


### فحص Supabase الفعلي — قراءة فقط، 2026-12-29

تم التحقق من مشروع Supabase المسمى `al-maaref-platform` (الحالة `ACTIVE_HEALTHY`) دون تنفيذ أي كتابة:

- آخر migration مسجل في قاعدة البيانات هو `20261227232834_fail_closed_platform_feature_controls`؛ لا تظهر ترحيلات PR #79 بتاريخ 29 ديسمبر ضمن سجل الإنتاج.
- جداول `platform_admin_staff` و`support_cases` و`support_case_messages` موجودة وRLS مفعّل عليها؛ عدد سجلات موظفي المنصة وتذاكر الدعم في القراءة الحالية صفر. لذلك لا توجد حسابات موظفي دعم مضافة للإنتاج يمكن اعتبارها جاهزة للاستخدام.
- جداول الصالونات/حجوزاتها غير موجودة في مخطط `public` الحالي؛ الصالونات ما زالت غير منفذة في قاعدة الإنتاج.
- إعداد `bus_service` مفعّل في `platform_feature_controls`.
- قراءة الخطوط الحالية: «الحي 16» غير نشط، محطة نشطة واحدة، بلا أسعار مقاطع أو ربط عكسي. «العبور الجديدة _الشباب» نشط، 3 محطات نشطة و3 أسعار مقاطع، لكن بلا ربط عكسي.
- توجد رحلة واحدة بحالة `open` على خط العودة، أُنشئت في 14 ديسمبر 2026، و`ended_at` فارغ، ولا توجد حجوزات غير ملغاة مرتبطة بها وقت القراءة.

**قرار السلامة:** لم أُغلق الرحلة، ولم أعدّل الخطوط أو الأسعار أو حالة `bus_service`، ولم أضف موظفين أو جداول صالونات إلى الإنتاج. يلزم تأكيد المالك لانتهاء الرحلة المفتوحة قبل تعديل مسار العودة، واعتماد قواعد MVP قبل إنشاء جداول الحجز للصالونات.


### عائق حجز الباص المكتشف من مراجعة RPC الفعلي

- واجهة العميل في `bus.html` تستعلم عن الرحلات ذات الحالة `open/full` فقط، ولا تستبعد الرحلات القديمة حسب `opened_at`.
- دالة `public.bus_book_seats` في الإنتاج تتحقق من حالة الرحلة وإغلاق الصعود والمحطات والأسعار والسعة، لكنها لا تتحقق من عمر الرحلة أو وقت انتهاء صلاحيتها.
- نتيجة القراءة الحالية تؤكد وجود رحلة مفتوحة منذ 14 ديسمبر 2026 دون `ended_at`، وميزة `bus_service` مفعلة.
- لذلك لا يكفي إخفاء الرحلة من الواجهة وحدها؛ يجب إضافة شرط انتهاء صلاحية على مستوى RPC أيضًا، مع حد زمني معتمد، واختبار سلبي يثبت رفض الحجز المباشر للرحلة القديمة.

**لم أغيّر حالة الرحلة أو إعداد الخدمة.** لا أضع حدًا زمنيًا افتراضيًا في قاعدة الإنتاج دون اعتماد سياسة مدة الرحلة، ولا أُغلق الرحلة قبل تأكيد أنها انتهت. هذه بوابة تمنع إعلان حجز الباص جاهزًا بالكامل.


### إصلاح الرحلات المفتوحة القديمة — اختبارات مكتملة على فرع التطوير، 2026-12-29

- أضيفت migration مرشحة `20261229180000_reject_stale_bus_trip_requests.sql` تنشئ trigger قبل الإدراج على `bus_bookings` و`bus_waitlist`. تمنع طلبًا جديدًا إذا كان `opened_at` أقدم من 24 ساعة أو في المستقبل. الحماية في قاعدة البيانات، فلا تعتمد على إخفاء الرحلة من الواجهة وحده.
- واجهة `bus.html` تطلب الرحلات المفتوحة ضمن نافذة `opened_at` من الآن ناقص 24 ساعة حتى الآن.
- اختبار Chromium/Playwright على بيانات محاكاة أثبت ظهور الرحلة الحديثة فقط وإخفاء رحلة عمرها 25 ساعة ورحلة مستقبلية.
- اختبار PostgreSQL 16 مؤقت أثبت السماح بالرحلة الحديثة ورفض إدراج حجز على الرحلة القديمة، ورفض إدراج قائمة انتظار عليها، ورفض الرحلة المستقبلية.
- تشغيل Playwright ناجح: [52555813295](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52555813295).
- تشغيل PostgreSQL المؤقت ناجح: [52555813294](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52555813294).
- **لم تُطبّق migration على Supabase الإنتاجي.** آخر migration إنتاجية ما زالت `20261227232834_fail_closed_platform_feature_controls`.
- أُعيد فحص الرحلة الإنتاجية: ما زالت `open`، و`opened_at=2026-12-14 07:25:03+00`، و`ended_at=NULL`، ولا توجد حجوزات غير ملغاة. لم نغلقها أو نغير أي بيانات.
- نافذة 24 ساعة هي سياسة حماية مبدئية محافظة في فرع التطوير، وليست إعدادًا معتمدًا على الإنتاج؛ يجب اعتماد مدة صلاحية الرحلة قبل الدمج والنشر.

**قرار الباص:** اختبار الكود المرشح ناجح في بيئات مؤقتة، لكن الإنتاج لم يتغير والرحلة القديمة ما زالت مفتوحة. لا نعلن الجاهزية ولا نربط الاتجاهين حتى يؤكد المشغل انتهاء الرحلة وتُعتمد سياسة انتهاء الصلاحية وبيانات الذهاب والعودة.


### اعتماد قاعدة انتهاء رحلة الباص بعد 90 دقيقة — تحديث 2026-12-29

- أكد مالك المنتج أن أي رحلة تُغلق تلقائيًا بعد 90 دقيقة من بدايتها. وقت البداية هو `bus_trips.opened_at` الذي يُنشأ عند نجاح `bus_start_trip`.
- تم تحديث migration المرشحة لتشغيل `private.bus_close_expired_trips()` كل دقيقة عبر `pg_cron`، وإكمال الرحلات `open/full` بعد 90 دقيقة مع تسجيل `boarding_closed_at` و`ended_at`.
- تم تضييق واجهة العميل وحماية إدراج الحجز وقائمة الانتظار إلى 90 دقيقة.
- اختبار PostgreSQL المؤقت يغطي بقاء رحلة 89 دقيقة مفتوحة وإغلاق رحلات 90+ دقيقة، بما فيها الرحلات ذات الحالة `full`. اختبار Chromium يغطي ظهور الرحلة الحديثة وإخفاء رحلة 91 دقيقة والرحلة المستقبلية.
- بناءً على تأكيد المالك، أُغلقت الرحلة القديمة المحددة في الإنتاج إغلاقًا إداريًا لمرة واحدة: `24ea9867-b436-4a5c-8039-3f2c81cef214`، وأصبحت `completed` مع تسجيل وقت الإغلاق. لم تتغير الحجوزات.
- **تنبيه نشر:** قاعدة الإغلاق التلقائي الجديدة موجودة في فرع التطوير فقط حتى الآن. لم تُطبّق migration على الإنتاج، لذلك لا يعمل المجدول الجديد في الإنتاج قبل اعتماد ونشر الترحيل.


**نتيجة التحقق بعد اعتماد حد 90 دقيقة:**
- PostgreSQL regression: نجاح على commit `9d8f9e6daae48a1989d4656a6d6f498992e6082a`، التشغيل [52557416149](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52557416149). سجل الاختبار: رحلة 89 دقيقة بقيت مفتوحة، ورحلات 90+ دقيقة بحالتي open/full أُغلقت، والحجز وقائمة الانتظار بعد الانتهاء رُفضا.
- Playwright/Chromium: نجاح على commit `5576033b720feff278c35aa59f0cd79517b25fa7`، التشغيل [52557326257](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52557326257).
- دقة المجدول: يفحص كل دقيقة، لذا يحدث الإغلاق في أول دورة بعد بلوغ 90 دقيقة (بحد أقصى يقارب دقيقة إضافية).


### تفعيل قاعدة الـ90 دقيقة على Supabase Production — تم التحقق

- طُبقت migration على مشروع Supabase الإنتاجي عبر `apply_migration` وسُجلت رسميًا باسم `auto_close_bus_trips_after_90_minutes`، الإصدار `20261229155509`.
- تم التحقق من وجود وظيفة `private.bus_close_expired_trips()` في الإنتاج.
- تم التحقق من وجود مشغل pg_cron نشط: `maaref-bus-auto-close-trips`، job ID `9`، الجدولة `* * * * *` (كل دقيقة).
- تم التحقق من وجود مشغلي INSERT على `bus_bookings` و`bus_waitlist` لرفض أي طلب بعد انتهاء 90 دقيقة.
- لا توجد رحلات `open/full` متبقية في الإنتاج وقت التحقق.
- رحلة 14 ديسمبر المحددة أصبحت `completed`، وتم التحقق من تسجيل وقتي الإغلاق والنهاية.
- ملاحظة تشغيلية: الإغلاق التلقائي يتم في أول دورة مجدولة بعد بلوغ 90 دقيقة، أي في حدود دقيقة إضافية كحد أقصى.


### إشعارات الإغلاق التلقائي لرحلات الباص — 2026-12-29

- أضيفت migration مرشحة `20261229170000_notify_bus_trip_auto_closed.sql` إلى PR #80.
- عند انتقال رحلة من `open/full` إلى `completed` بعد مرور 90 دقيقة على `opened_at`، ينشئ trigger إشعارًا للسائق، ولكل راكب حالته `confirmed/boarded`، ولكل مستخدم ما زال في قائمة الانتظار.
- يستخدم الإشعار `private.queue_maaref_notification` الموجودة بالفعل، مع مفاتيح أحداث فريدة تمنع التكرار. تُنشأ مهام القنوات وفق آلية الإشعارات الحالية؛ هذا لا يثبت وصول Push أو WhatsApp أو تشغيل صوت الخلفية على جهاز فعلي.
- لا تُلغى الحجوزات ولا تتغير حالات الدفع أو أرصدة المستخدمين. لا تُرقّى قائمة الانتظار بعد إغلاق الرحلة.
- التغيير على فرع التطوير فقط. لم تُطبق هذه migration على Supabase Production، ولم يتم دمج PR #80 أو نشر الواجهة.


### إشعارات إغلاق الباص — توسيع اختبار القبول، 2026-12-29

- أضيفت migration مرشحة `20261229170000_notify_bus_trip_auto_closed.sql` على فرع PR #80. تعتمد على `private.queue_maaref_notification(uuid,text,text,text,text,text,jsonb)` الموجودة فعليًا في الإنتاج؛ وهي تنشئ سجل إشعار فريدًا ثم مهمتي Push وWhatsApp عبر جدول المهام القائم.
- Trigger يعمل فقط عند انتقال الرحلة من `open/full` إلى `completed` بعد انقضاء 90 دقيقة من `opened_at`. يوجه إشعارًا للسائق، والركاب ذوي الحالة `confirmed/boarded`، وقائمة الانتظار ذات الحالة `waiting`. لا يرسل إشعارًا للطلبات الملغاة.
- اختبار PostgreSQL المؤقت توسع ليغطي: رحلة أقل من 90 دقيقة، رحلة تجاوزت 90 دقيقة، رحلة ممتلئة، رفض الحجز والانتظار المتأخرين، إشعارات الأدوار الثلاثة، استبعاد الملغي، إنشاء مهمتي Push وWhatsApp لكل إشعار، وعدم التكرار عند إعادة تشغيل الإغلاق.
- الاختبار لا يثبت تسليم Push/WhatsApp إلى أجهزة فعلية؛ يثبت فقط إنشاء الإشعار ومهام الإرسال في قاعدة اختبار مؤقتة. الصوت بالخلفية يحتاج جهاز Android وحسابات اختبار فعلية.
- التشغيل الجديد [52559736788](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52559736788) بدأ على PostgreSQL مؤقت، وما زالت نتيجته النهائية قيد الانتظار عند كتابة هذا التحديث.
- لم تُطبق migration الإشعارات على الإنتاج، ولم يُدمج PR #80 أو يُنشر.


- تصحيح سجل الاختبار: التشغيل الأول [52559736788](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52559736788) كشف خطأً في fixture الخاص بدالة الطابور التجريبية (سقط تمرير `target_path` إلى INSERT)، وليس خطأً في migration التطبيقية. تم تصحيح fixture ليطابق تعريف دالة الإنتاج، وأضيف تأكيد صريح أن حالات الحجوزات وقائمة الانتظار لا تتغير عند إغلاق الرحلة. إعادة التشغيل [52559924654](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52559924654) قيد التنفيذ؛ لا تُعلن النتيجة قبل اكتماله.


- **نتيجة إعادة التشغيل المصححة:** نجح GitHub Actions [52559924654](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52559924654) بالكامل على PostgreSQL 16 مؤقت. أظهر سجل SQL صراحةً: رحلة 89 دقيقة بقيت مفتوحة؛ الرحلات المفتوحة/الممتلئة بعد 90 دقيقة أُغلقت؛ الحجز والانتظار المتأخران رُفضا؛ أُنشئت إشعارات للسائق والركاب النشطين وقائمة الانتظار مرة واحدة؛ استُبعد الراكب الملغي؛ أُنشئت مهام Push وWhatsApp؛ ولم تتغير حالات الحجوزات أو الانتظار. هذا يثبت قاعدة البيانات والطابور فقط، وليس تسليم الرسائل الخارجية أو الصوت على Android.
