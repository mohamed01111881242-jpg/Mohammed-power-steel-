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

## بوابات القبول
1. فحص schema الفعلي لجدول qafla.ai_approval_requests وقيود execution_status وحقول timestamps.
2. اختبار قطع اتصال Meta في المراحل قبل الإرسال وبعد الإرسال وقبل تسجيل الرد.
3. إثبات آلية idempotency/reconciliation قبل أي إعادة إرسال آلية.
4. إنشاء fixture لاختبار تسلسل الطلب الأب والطلب الفرعي وoffer acceptance وtrigger guard على PostgreSQL مؤقت.
5. تشغيل الاختبارات على CI وتسجيل النتائج قبل اقتراح migration تنفيذية.

## حدود هذا التقرير
مراجعة ساكنة فقط. لم تُرسل رسائل إلى عملاء، ولم تُستدعَ Meta APIs، ولم تُعدل بيانات فعلية، ولم تُغير أسرار أو إعدادات إنتاج.
