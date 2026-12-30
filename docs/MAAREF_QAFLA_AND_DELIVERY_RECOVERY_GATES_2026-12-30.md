# مراجعة فجوات استعادة قَفلة وإثبات تسليم معارف — 2026-12-30

## النطاق
مراجعة ساكنة للملفات الموجودة على main:
- `supabase/functions/qafla-execute-approved-action/index.ts`
- `supabase/functions/qafla-send-message/index.ts`
- `supabase/functions/qafla-ai-governor/index.ts`
- `supabase/migrations/20261130150000_secure_service_request_completion.sql`
- `supabase/migrations/20261212151611_restore_complete_service_request_rpc.sql`
- `supabase/migrations/20261212233412_restrict_direct_service_request_updates.sql`
- `supabase/migrations/20261213151700_fix_delivery_handoff_customer_identity.sql`
- `supabase/tests/fixtures/main-replay-bootstrap/20261204005113_delivery_handoff_otp_proof_and_status_guard.sql`

لا توجد تعديلات على الكود التنفيذي أو قاعدة البيانات أو الأسرار في هذا التقرير.

## قَفلة: خطر حالة التنفيذ العالقة
الوظيفة `qafla-execute-approved-action`:
1. تتحقق من JWT، وعضوية النشاط، ودور المستخدم، وأن الموافقة approved ومن صاحب قرار الموافقة.
2. تحجز الطلب بتغيير `execution_status` من pending/failed إلى executing بشرط ذري.
3. ترسل إلى Meta بعد التحقق من القناة ونافذة WhatsApp.
4. بعد استجابة Meta، تسجل الرسالة وتحدّث حالة الموافقة إلى executed.

الفجوة المؤكدة من الكود: إذا توقفت الوظيفة بعد حجز executing وقبل إتمام كتابة النتيجة، لا يظهر مسار lease/expiry أو reconciler يعيد الحالة إلى وضع قابل للمراجعة. كما أن إعادة المحاولة الآمنة ليست مجرد تغيير executing إلى failed: قد تكون Meta قبلت الرسالة بينما انقطع الاتصال قبل استلام الرد أو حفظه، وبالتالي إعادة الإرسال قد تكرر رسالة العميل.

### قرار آمن مطلوب قبل التعديل
- لا تعِد إرسال أي إجراء ذي حالة نتيجة غير معروفة تلقائيًا.
- أضف حالات منفصلة تميز `failed_before_send` عن `outcome_unknown` و`executed`، أو ما يعادلها بعد مراجعة schema.
- خزّن execution attempt id ووقت الحجز ومرجع مزود الرسائل إن توفر.
- أضف reconciliation لا يرسل رسالة: يبحث عن نتيجة مزود مؤكدة/سجل webhook أو يطلب مراجعة بشرية عند عدم إمكان الحسم.
- لا تسمح بإعادة محاولة `outcome_unknown` إلا بعد إثبات عدم الإرسال أو بعد اعتماد آلية idempotency موثقة من المزود.
- يجب أن يكون هناك قيد فريد مناسب على attempt/idempotency داخل قاعدة البيانات، مع اختبارات تزامن وقطع اتصال بعد استجابة المزود وقبل كتابة قاعدة البيانات.

لم يتم تطبيق هذه التغييرات لأن ضمان عدم تكرار side effect الخارجي يتطلب أولاً التحقق من إمكانات idempotency/reconciliation لمزودي Meta، ومراجعة schema الفعلي لـ qafla.ai_approval_requests.

## معارف: إثبات التسليم وإكمال الطلب
الوظيفة `submit_delivery_handoff_proof` في migration `20261213151700`:
- تتحقق من المندوب المسند وحالة heading_to_customer.
- تتحقق من رمز التسليم، وصورة خاصة مرتبطة بالمهمة، وتوقيع، وإحداثيات.
- تسجل proof وتستهلك الرمز وتحدث assignment إلى delivered.
- ثم تحدث طلب الخدمة والطلب الأب إلى completed عندما تكون الحالة open أو in_progress.

في المقابل، RPC `complete_service_request` في migrations `20261130150000` و`20261212151611` تشترط:
- الحالة السابقة in_progress فقط.
- وجود عرض accepted مرتبط بالطلب.
- عضوية العميل بصلاحية owner/admin/manager.

### النتيجة
يوجد اختلاف واضح بين عقد إكمال الطلب في RPC وبين شرط التحديث داخل إثبات التسليم (open أو in_progress، دون فحص العرض المقبول داخل نفس الدالة). لا يمكن من المراجعة الساكنة وحدها الجزم بأن trigger آخر سيمنع أو يسمح بكل انتقال؛ لذلك لا يصح وصفه كخلل runtime مثبت قبل اختبار محلي شامل.

### اختبارات مطلوبة قبل إصلاح الكود
- طلب open بلا عرض مقبول + proof صالح: يجب ألا يُغلق الطلب الأب/الفرعي بشكل غير متسق.
- طلب in_progress بعرض accepted + proof صالح: assignment يصبح delivered والطلب/الأب completed مرة واحدة.
- طلب already completed + إعادة إرسال نفس proof: رفض/استجابة idempotent دون proof/event/notification مكرر.
- company assignment وplatform assignment على حدة.
- فشل notification بعد تثبيت proof: لا يعيد تنفيذ التسليم ولا يكرر إثباته؛ يجب أن تكون notification outbox قابلة لإعادة المحاولة.
- التأكد من أن تحديث parent لا يسبق استيفاء شروطه، وأن جميع انتقالات الحالة تسجل timeline.

لم تتم إضافة migration أو تغيير دالة الإثبات قبل تشغيل هذه الاختبارات على Supabase مؤقتة؛ لأن تعديل شرط الحالة مباشرة قد يسبب إغلاقاً زائفاً أو يمنع طلبات صحيحة.

## توسيع تحليل فشل قَفلة من حدود التنفيذ الفعلية

تمت مراجعة حدود الاتصال والتسجيل في Edge Function، وتظهر نقاط توقف مستقلة:

| نقطة التوقف | ما يمكن إثباته | قرار الاستعادة الآمن |
|---|---|---|
| قبل حجز executing | لم يبدأ إرسال Meta | يمكن السماح بإعادة المحاولة بعد إعادة التحقق من الموافقة |
| بعد الحجز وقبل fetch | لم يثبت إرسال خارجي | لا تُحرر الحالة آلياً قبل إثبات أن fetch لم يبدأ |
| أثناء fetch / انقطاع الاتصال | نتيجة الإرسال غير معروفة | وسم للمراجعة/reconciliation، ولا إعادة إرسال تلقائية |
| Meta أعادت رفضاً HTTP واضحاً | لم تقبل الطلب وفق الاستجابة | فشل قابل لإعادة المحاولة فقط بعد تصنيف الخطأ وتطبيق backoff |
| Meta أعادت نجاحاً ثم فشل إدراج الرسالة | الإرسال تم، والسجل المحلي ناقص | reconciliation باستخدام provider message id؛ لا إعادة إرسال |
| نجح إدراج الرسالة وفشل تحديث الموافقة | الرسالة مسجلة لكن حالة الموافقة قديمة | مزامنة الحالة من سجل الرسالة/المعرف الخارجي، دون إرسال |

### ملاحظات تنفيذية إضافية
- استدعاء `fetch` لا يظهر داخل `try/catch` مخصص؛ خطأ الشبكة قد يترك `execution_status=executing`.
- بعد استجابة Meta الناجحة، يتم إدراج الرسالة ثم تحديث المحادثة ثم تحديث الموافقة. فشل بعض الكتابات لا يعكس بالضرورة فشل الإرسال الخارجي.
- لا يوجد في جسم طلب Meta الحالي مفتاح idempotency واضح موثق في الكود. لا نفترض أن مزود Meta يقبل مفتاحاً مخصصاً أو يضمن deduplication.
- `provider_message_id` هو أفضل معرّف متاح للتسوية بعد النجاح إذا وصل الرد وتم حفظه، لكنه لا يحل حالة انقطاع الاتصال قبل استلام الرد.
- ينبغي أن تكون عملية reconciliation للقراءة/التسوية فقط، مع سجل تدقيق، وصلاحية إدارية محددة، ولا تنفذ POST إلى Meta.

### سيناريوهات الاختبار الموسعة
1. محاكاة رفض HTTP قبل الإرسال: الحالة لا تبقى executing، ويسجل سبب مصنف.
2. محاكاة network timeout بعد بدء الطلب: النتيجة unknown ولا يحدث retry آلي.
3. محاكاة Meta success مع فشل insert على messages: لا تتكرر الرسالة، ويظهر نقص السجل للمراجعة.
4. محاكاة Meta success مع فشل update على approval: reconciliation يربط provider_message_id ويسوي الحالة دون إرسال.
5. طلبان متزامنان لنفس approval: claim واحد فقط يصل إلى fetch.
6. مستخدم مختلف عن reviewed_by أو عضو tenant غير نشط: يرفض قبل claim وأي اتصال خارجي.
7. موافقة مرفوضة أو غير معتمدة: يرفض قبل claim وأي اتصال خارجي.

هذه اختبارات تصميم/قبول مطلوبة؛ لم يتم الادعاء بتنفيذها أو اجتيازها في هذا التغيير.

## تدقيق تنفيذي إضافي لقَفلة من نسخة main الحالية

تمت قراءة النسخة الحالية من:
- `supabase/functions/qafla-execute-approved-action/index.ts`
- `supabase/functions/qafla-send-message/index.ts`
- `supabase/migrations/20261201210110_harden_maaref_ai_approval_rpc.sql`
- `supabase/migrations/20261201210329_keep_ai_approval_rpc_invoker.sql`

### نتائج دقيقة من مسار تنفيذ الموافقة
1. الحجز ذري على مستوى صف الموافقة: التحديث مشروط بـ `status=approved` و`execution_status IN (pending, failed)`، ويجب أن يرجع صف واحد فقط.
2. الوظيفة لا تسمح بتنفيذ approval من مستخدم غير `reviewed_by`، وتتحقق من عضوية tenant النشطة ودور owner/admin/manager قبل claim.
3. الأخطاء التي تمر عبر helper `fail()` تعيد حالة التنفيذ إلى failed. لكن استدعاء `fetch(endpoint, ...)` غير محاط بمعالجة استثناء مستقلة؛ ففشل الشبكة/انقطاع الاتصال قد يترك الحالة executing.
4. إذا أعادت Meta نجاحاً ثم فشل إدراج الرسالة، تحاول الوظيفة تحديث الموافقة إلى executed مع `execution_error` يوضح أن الإرسال تم لكن التسجيل المحلي فشل. هذا يمنع retry المعتاد، لكنه يحتاج reconciliation لسجل المحادثة.
5. تحديث `conversations.last_message_at` لا يفحص خطأه. كذلك إذا فشل تحديث approval بعد الإرسال، تُسجل نتيجة `sent_but_status_update_failed` في سجل الإجراء، لكن لا توجد آلية تسوية مثبتة.
6. إذا لم تُرجع Meta معرف رسالة، قد يُحفظ `provider_message_id=null`; يلزم اعتبار هذه الحالة نقص دليل في reconciliation وعدم التخمين.
7. لا يظهر مفتاح idempotency موثق في payload أو request headers لطلبات Meta في الدالتين.
8. migration الحالية في schema العام تخص `ai_action_approvals` و`ai_action_log`، بينما Edge Function الخاصة بقَفلة تعمل في schema `qafla` على `ai_approval_requests`. لذلك لا يجوز اعتبار migration العامة دليلاً على بنية جدول قَفلة أو قيوده؛ يلزم فحص migrations المنشئة لـ schema qafla والجدول نفسه قبل اقتراح تغيير.

### قرار فني
لا نضيف catch يعيد الحالة إلى failed لكل exception؛ لأن exception أثناء fetch قد تعني أن مزود الرسائل استلم الطلب بالفعل. لا نضيف lease يعيد تنفيذ executing تلقائياً. المطلوب أولاً: سجل محاولة منفصل/حالة نتيجة غير معروفة، وتحديد provider event أو سجل reconciliation موثوق، ثم اختبارات fault-injection على mock provider لا تتصل بـ Meta الحقيقية.

### تغطية CI
تم رصد أن فحص JavaScript للـ head الحالي نجح. إعادة تشغيل migrations لنسخة اختبار إثبات التسليم أُلغيت بعد بدء تشغيل أحدث، فلا تُحسب نجاحاً. يجب انتظار تشغيل إعادة التشغيل المرتبط بأحدث commit وعدم احتساب الإلغاء كنجاح.

## بوابات القبول
1. فحص schema الفعلي لجدول qafla.ai_approval_requests وقيود execution_status وحقول timestamps.
2. اختبار قطع اتصال Meta في المراحل قبل الإرسال وبعد الإرسال وقبل تسجيل الرد.
3. إثبات آلية idempotency/reconciliation قبل أي إعادة إرسال آلية.
4. إنشاء fixture لاختبار تسلسل الطلب الأب والطلب الفرعي وoffer acceptance وtrigger guard على PostgreSQL مؤقت.
5. تشغيل الاختبارات على CI وتسجيل النتائج قبل اقتراح migration تنفيذية.

## حدود هذا التقرير
مراجعة ساكنة فقط. لم تُرسل رسائل إلى عملاء، ولم تُستدعَ Meta APIs، ولم تُعدل بيانات فعلية، ولم تُغير أسرار أو إعدادات إنتاج.
