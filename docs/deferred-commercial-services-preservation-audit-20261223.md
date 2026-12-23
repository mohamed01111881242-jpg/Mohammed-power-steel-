# سجل حماية الخدمات المؤجلة — 2026-12-23

الحالة: جرد حماية على فرع التطوير فقط.
الفرع: `feature/maaref-commercial-platform`
الهدف: إبقاء الخدمات والملفات التي خرجت مؤقتًا من أولوية التنفيذ محفوظة وقابلة للعودة، دون حذفها أو دمجها قسرًا في المنيو الحالي.

## القرار التنفيذي

1. أولوية التنفيذ الحالية هي المنيو الإلكتروني واختباراته.
2. الخدمات المؤجلة تبقى في المستودع؛ لا حذف لصفحاتها أو مواصفاتها أو migrations أو اختباراتِها لمجرد تأجيل تشغيلها.
3. وجود صفحة Preview أو مواصفة لا يعني أن الخدمة مرتبطة بقاعدة البيانات أو جاهزة للإنتاج أو للبيع.
4. لا تُفعّل خدمة مؤجلة في الإنتاج ولا تُطبّق migrations الخاصة بها تلقائيًا.
5. لا نغيّر نطاق خدمة مؤجلة أو نعيد تصميمها أثناء عمل المنيو إلا لإصلاح كسر يمنع البناء أو يهدد خدمة أخرى، مع اختبار مستقل.
6. أي تنظيف مستقبلي يجب أن يميز بين الملفات غير المستخدمة فعلًا والملفات المحفوظة عمدًا، ويمنع الحذف الجماعي.
7. لا دمج إلى main ولا تعديل على Supabase production ضمن هذا المسار.

## جرد ملفات الحماية

| المجال | الملفات/المراجع المحفوظة | الحالة الحقيقية |
|---|---|---|
| الرياضة والملاعب والفرق والدوريات | `commercial-sports-founder-activation-preview.html`, `commercial-sports-founder-review-preview.html`, `commercial-sports-league-operations-preview.html`, `commercial-youth-sports-hub-preview.html`, `commercial-youth-sports-roles-preview.html`, `commercial-youth-sports-store-preview.html`, `sports-company-dashboard-preview.html`, `sports-customer-booking-preview.html`, `sports-customer-hub-preview.html`, `sports-league-management-preview.html`, `sports-team-captain-preview.html`, `sports-team-open-play-preview.html`, `sports-scout-admin-preview.html`, `sports-scout-portal-preview.html` | نماذج وتجارب ومواصفات؛ ليست تشغيلًا إنتاجيًا متكاملًا. |
| الحجوزات متعددة القطاعات | `commercial-booking-engine-preview.html` | نموذج موحد لتجارب حجوزات الملاعب والصالونات والعيادات والعقارات والفنادق والقاعات والتأجير؛ يحتاج backend ذريًا وعزلًا واختبارات. |
| الطبي والصيدليات | `commercial-medical-pharmacy-operations-preview.html`, `docs/maaref-medical-product-implementation-and-test-spec.md` | مواصفات ونموذج؛ لا سجلات سريرية ولا صرف دوائي إنتاجي. |
| الصالونات والسبا | `commercial-salon-operations-preview.html`, `docs/maaref-salon-implementation-and-test-spec.md` | معاينة محلية ومواصفات؛ لا محرك حجز خادمي مكتمل. |
| العقارات والفنادق والقاعات وتأجير السيارات/المعدات | `commercial-property-hotel-venue-rental-preview.html`, `commercial-booking-engine-preview.html` | نماذج/كتالوج؛ لا حجز إنتاجي أو تحصيل أو عقود فعلية. |
| النقل والتعليم والمقاولات | `commercial-transport-education-contractors-preview.html` | معاينة تفاعلية محلية؛ لا تعامل كأنها نظام تشغيل إنتاجي. |
| مرسال معارف والتوصيل عند الطلب | `commercial-on-demand-delivery-preview.html`, `commercial-delivery-batch-preview.html`, `docs/commercial-on-demand-delivery-spec.md` | نموذج ومحاكاة ومواصفة؛ لا تعني اكتمال دورة التشغيل التجارية. |
| الباص والرحلات | `bus.html`, `bus-admin.html`, `bus-routes-admin.html` | محفوظة ضمن المستودع؛ مؤجلة عن الأولوية الحالية ولا تُحذف. |
| المطاعم وإدارة الطلبات | `restaurant.html`, `restaurant-checkout.html` | مسار تشغيلي قائم قيد الاختبار؛ مستقل عن المنيو الأساسي. |
| المنيو الإلكتروني | `digital-menu-manager.html`, `storefront.js`, `restaurant-checkout.html` | أولوية التنفيذ الحالية؛ لا إعلان جاهزية للبيع قبل اختبارات القبول الكاملة. |

## فحوص الجرد في هذه المراجعة

- تم فحص شجرة الملفات على فرع التطوير عند HEAD:
  `c73f594d6bc54f3326d8038a6116d645f1ff1e41`.
- الملفات الأساسية المذكورة أعلاه موجودة في شجرة الفرع وقت الفحص.
- `commercial-tenant-control-preview.html` يحتوي على مفاتيح اختيار مستقلة للمنتجات والأنشطة، ومنها الحجوزات والتوصيل والمنيو والمطاعم والطبي والصيدليات والصالونات والرياضة والعقارات والفنادق والقاعات والتأجير والنقل والتعليم.
- `commercial-product-showcase.html` يعرض نماذج مرسال معارف والطبي/الصيدليات والصالونات والرياضة والمنيو وإدارة المطاعم.
- `commercial-admin-preview.html` يحتوي على مداخل للمنتجات والأنشطة ومصفوفات تشغيلية تشمل الرياضة والصالونات والطبي والصيدليات والعقارات والفنادق والقاعات والتأجير والمطاعم والتوصيل والنقل والتعليم والمقاولات.
- هذه مراجعة وجود ملفات ومراجع مصدرية فقط؛ ليست اختبار تشغيل لكل نموذج أو تحققًا من صلاحيات backend.

## اختبار الحماية المستمر

أُضيف فحص آلي بسيط يتحقق من وجود الملفات المرجعية الأساسية ومن بقاء مفاتيح المنتجات/الأنشطة في شاشة تهيئة الشركات. يفشل الفحص إذا حُذفت ملفات الحماية أو اختفت مفاتيح الكتالوج. لا يثبت هذا الاختبار جاهزية أي منتج، لكنه يمنع حذفًا عرضيًا أثناء تركيز العمل على المنيو.

## ترتيب العودة بعد المنيو

1. استكمال اختبار المنيو الأساسي والـ checkout والعزل والصلاحيات.
2. استعادة مسار migrations التاريخية كمسار مستقل ومحدود.
3. اختيار منتج مؤجل واحد في كل مرة، ثم ربطه بقاعدة اختبار معزولة واختبارات صلاحيات وتزامن.
4. عدم نقل أي منتج إلى الإنتاج قبل معاينة مستقلة واختبار متصفح وهاتف حقيقي وموافقة منفصلة.
