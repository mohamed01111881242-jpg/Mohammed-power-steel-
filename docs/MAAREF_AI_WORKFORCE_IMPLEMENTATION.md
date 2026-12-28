# Maaref AI Workforce — Implementation Plan

## Scope
Internal Maaref operations only. Initial team: executive lead, customer care, sales/subscriptions, marketing, finance, delivery/bus operations, technical support, data quality/analysis, and data-entry specialist.

## Free-work branch safety rules
- Active no-cost work branch: `feature/maaref-ai-workforce-free`.
- Do not create a Supabase paid development branch, apply SQL, deploy Edge Functions, add paid AI provider keys, or merge into production without a separate explicit owner approval.
- Current `ai-workforce.html` is intentionally in `PREVIEW_ONLY = true` mode: anyone with the link can view the generic employee roster, and all demo chats/tasks/meetings stay in that browser's localStorage. It does not authenticate, call the AI Edge Function, read private records, or write to production. Owner-only authentication is enforced by the future backend endpoint, but the page must switch to the authenticated owner gate before connecting to live workforce data.
- Employee keys are aligned with the SQL seed keys (`customer_care`, `operations`, `technical_support`, `data_analyst`, `data_entry`) to prevent future integration mismatches.

## Current branch deliverable
- Arabic RTL workforce workspace with responsive employee cards, animated avatars, employee search, and role-specific local demo replies.
- Local task board: create tasks, assign them to one of the nine roles, set priority, and mark completion; data stays in browser localStorage.
- Local meeting lifecycle: require selected participants before start, prevent duplicate active meetings, block ending a meeting before it starts, record start time/duration/participants/agenda, and retain up to 50 meeting records locally.
- Local activity history: retain up to 50 recent workforce actions in this browser; employee search and category filters now work together.
- Meeting setup includes a title, agenda, and selected participants; the local meeting record is stored in browser localStorage.
- Individual employee chat window and team meeting participant selector.
- Tasks and reporting sections.
- The live workforce backend is designed to be restricted to the immutable platform owner through `private.is_platform_admin()`; organization owners and delegated platform staff are denied. The current public preview contains only generic demo content and is not owner-authenticated.
- Explicit preview labels: messages, tasks, meetings, and activity history are local demo interactions, not live AI inference, shared cross-device persistence, or audio/video. Local records can be cleared by the browser and are not a backup.

## Backend foundation added in this branch
- Added `supabase/functions/maaref-ai-workforce/index.ts` as an owner-authenticated Edge Function.
- Supported API actions: list enabled employees and tasks, create an assigned task, update task status through an explicit transition map, create an agenda-based meeting with selected employees, start/complete meetings with conditional status guards, and send a message to an individual employee.
- Task completion is not an automatic employee action: the task must first reach `needs_approval`, and the platform owner must send `confirm_completion: true`. Task updates use the expected current status as a compare-and-set guard to prevent stale concurrent changes. Every status change writes an audit event; audit failure is surfaced rather than silently ignored.
- Meeting start is accepted only from `scheduled`; completion is accepted only from `in_progress`. Both transitions are recorded in the audit log. These are backend implementation contracts only; they are not live until the schema and Edge Function are deployed after approval.
- Authentication uses the caller's Supabase session and the database-backed `public.is_platform_owner()` RPC, which delegates to the existing `private.is_platform_admin()` authority; organization membership roles and editable user metadata are not trusted.
- Conversations and messages use the caller-scoped Supabase client so RLS remains in force. AI inference uses the server-side `OPENAI_API_KEY`; the model can be set with `OPENAI_MODEL` (default: `gpt-5-mini`).
- The function is committed to this review branch only. It has NOT been deployed. The SQL schema has NOT been applied. No provider key was added.
- Provider inference now fails closed unless the server-side `MAAREF_AI_ENABLED=true` flag is explicitly set. Do not set it until a persistent, tested daily spend ceiling and a separate owner approval are in place.
- All task/meeting mutation actions now fail closed in the Edge Function until reviewed transactional RPCs exist. This is intentionally a hard-coded false readiness gate, not an environment toggle, so configuration alone cannot enable partial writes.
- Production blocker identified in review: task/meeting state writes and their audit inserts are currently separate Data API calls, not one database transaction. Before live activation, move these transitions into reviewed transactional RPCs so a failed audit cannot leave an untracked state change.
- Until the schema and secrets are configured, the endpoint intentionally returns a setup error instead of pretending the employees are live.

## Production architecture before activation
1. Persist employee definitions, task assignments, conversations, messages, meetings, attendance, and audit events in Supabase.
2. Enable RLS on every exposed table. Restrict all workforce records to the platform owner/admin identity; never rely on user-editable profile metadata for authorization.
3. Route AI calls through a Supabase Edge Function. Keep provider API keys in server-side secrets only; never ship service-role or model keys to browser code.
4. Give each agent a versioned role prompt, allowed tools, explicit prohibited actions, confidence thresholds, and escalation rules.
5. Require owner approval for spending, external campaigns, refunds, wallet/ledger mutations, account suspension, deletion, permission changes, and production configuration.
6. Log every tool call, approval, rejection, and data mutation with actor, timestamp, target, and outcome.
7. Implement conversation memory with scoped retrieval; agents may only read the minimum data required for their assigned task.
8. Use Supabase Realtime for cross-device message updates after RLS and publication configuration are tested.

## Meeting modes
- Phase A: agenda-based asynchronous team meeting. Agents submit structured status, blockers, recommendations, and handoffs; executive agent produces minutes.
- Phase B: live text room with realtime messages and explicit participant turns.
- Phase C: optional voice/video only after choosing and integrating a supported provider; browser microphone/camera permissions and retention controls must be explicit.

## Acceptance tests
- Non-owner account is denied.
- Owner can open the workspace and see the nine approved roles.
- Each agent can only access data allowed by its role.
- Messages persist across reloads and authorized devices.
- Meeting minutes identify source records and mark unknowns rather than inventing status.
- No external action occurs without the required approval.
- Audit events are written for every sensitive action.
- No secret/service-role key appears in frontend assets or repository history.

## Remaining integration checks before any paid/live activation
- Confirm the exact published site origin before changing the Edge Function CORS allow-list; the current hard-coded origin must not be assumed correct.
- Confirm the Supabase Edge Function runtime environment variable names against the deployed project before deployment.
- Add an immutable-platform-owner integration test (including a normal organization owner and delegated staff denial) and validate every schema column against the Edge Function queries.

## Honest current status
The free-work branch contains the frontend foundation, a reviewed-draft persistence schema, and an owner-authenticated Edge Function implementation. It is still not a production AI workforce: the schema has not been applied, the function has not been deployed, OPENAI_API_KEY has not been configured, Realtime is not connected, and backend end-to-end tests remain outstanding. The isolated Chromium suite has passed 10/10 browser tests, and the safety contract has passed 29/29 checks; these do not prove live database or AI-provider operation.


## تحقق إضافي من قاعدة البيانات الحية — 7 ديسمبر 2026

- دالة `private.is_platform_admin()` موجودة، SECURITY DEFINER، و`search_path` فارغ، والتنفيذ مسموح للمستخدم المصادق عليه فقط وغير مسموح لـ anon.
- واجهة `public.is_platform_owner()` التي يستدعيها Edge Function غير موجودة حاليًا؛ لذلك يرفض endpoint التحقق قبل أي إجراء. Edge Function باسم `maaref-ai-workforce` غير منشورة ضمن الوظائف الحية.
- الجداول السبعة المطلوبة للموظفين غير موجودة في قاعدة البيانات الحية: agents, tasks, meetings, meeting_participants, conversations, messages, audit_log. ملف SQL الحالي ما زال مسودة تصميم فقط، وليس migration مطبقًا.
- واجهة `ai-workforce.html` تستخدم `is_platform_owner()` للتحقق من الدخول، بينما المهام والاجتماعات وسجل النشاط في الواجهة الحالية محفوظة محليًا في المتصفح. لا يوجد اتصال تشغيلي مكتمل مع Edge Function بعد.
- تم تقوية اختبار CI ليتحقق أن Edge Function يستدعي RPC المالك قبل تفريع أي action. نجح التشغيل [47876806668](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/47876806668)، بما فيه فحص Deno واختبار المالك/CORS واختبارات السلامة.
- قرار الإطلاق: لا ننشر Edge Function ولا نطبق مخطط الموظفين قبل مراجعة migration نهائية وسياسات RLS وامتيازات الجداول، ثم اختبار حساب المالك وحساب غير المالك. واجهة الموظفين تبقى تجريبية محلية بوضوح حتى ذلك الحين.


## توضيح مهم لوضع المعاينة — 8 ديسمبر 2026
- `ai-workforce.html` تعمل حاليًا مع `PREVIEW_ONLY = true`؛ لذلك صفحة العرض نفسها عامة لمن لديه الرابط، وليست بوابة مالك محمية في هذه المرحلة.
- لا تعرض الصفحة بيانات عملاء أو بيانات تشغيل، ولا تستدعي Edge Function، ولا تنفذ أي كتابة على Supabase. المحادثات والمهام والاجتماعات محلية على الجهاز فقط، وردود الموظفين محاكاة وليست ذكاء اصطناعي فعليًا.
- قبل ربط بيانات حقيقية، يجب إيقاف وضع المعاينة العام وتفعيل تسجيل الدخول وفحص `public.is_platform_owner()` بنجاح، ثم التحقق من رفض حساب مقدم الخدمة/العميل/المشرف غير المالك.
- واجهة backend في Edge Function مصممة لمالك المنصة فقط، لكنها غير منشورة، وRPC المالك والجداول غير موجودة في قاعدة البيانات الحية حتى الآن.


## متابعة تحقق الاختبارات ومراجعة الترحيلات — 28 ديسمبر 2026
- نجح GitHub Actions run [52238048194](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52238048194) على commit `774f4cbda350644027108fbeda81cbf4d49d7e48`: **31/31 فحص أمان** و**10/10 اختبارات Chromium**، مع رفع تقرير Playwright بنجاح. هذه اختبارات واجهة/عقود ثابتة وليست اختبار قاعدة بيانات أو إثباتًا لتشغيل AI حي.
- تم العثور على ملف الترحيل الأصلي `supabase/migrations/20261207120000_expose_platform_owner_check_for_ai_workforce.sql` في فرع العمل. تقرير المطابقة `docs/database/MAAREF_MIGRATION_RECONCILIATION_2026-12-07.md` يصنفه ضمن الملفات المحلية غير المسجلة في سجل Supabase الحي؛ لذلك لا يُعد مطبقًا ولا يجوز تطبيقه تلقائيًا.
- لا توجد في شجرة فرع العمل الحالية ترحيلات أصلية تنشئ جداول workforce السبعة. ملف `docs/database/MAAREF_AI_WORKFORCE_SCHEMA_DRAFT.sql` يظل مسودة تصميم فقط.
- سير Playwright الحالي لا يحتوي على PostgreSQL service ولا ينفذ اختبارات RPC أو RLS فعلية.
- أضيفت مواصفات غير تنفيذية للمعاملات الذرّية في `docs/database/MAAREF_AI_WORKFORCE_TRANSACTIONAL_RPC_CONTRACT.md`. لا يحتوي الملف على SQL ولا ينشئ موارد أو يغير قاعدة البيانات.
- بوابة الكتابة ما زالت مغلقة، ومفتاح مزود الذكاء الاصطناعي غير مفعّل. لا نشر ولا دمج ولا كتابة على الإنتاج.
