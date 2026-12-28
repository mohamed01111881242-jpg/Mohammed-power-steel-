# Automatic city catalog and administrative boundaries

Date: 2026-12-28
Status: implementation design and live-schema discovery; no production changes.

## Product decision

Maaref must provide city names, aliases, and available administrative boundaries automatically. A platform operator, employee, restaurant, courier, or delivery company must not have to create the national city list or draw every city polygon manually.

The same canonical geographic catalog must be reused by:
- customer address selection and geocoding;
- restaurant and provider city assignment;
- courier operating areas;
- delivery company coverage and inter-city eligibility;
- bus route origin/destination and stops;
- city demand and service availability;
- delivery pricing and route classification.

## Current verified gaps

1. `city_service_requests.city` currently defaults to the literal `العبور الجديدة`; the city capture migration does not resolve the customer's coordinates to a canonical city.
2. Delivery partner coverage currently compares free-text city names with case-insensitive trimmed text. This is fragile for spelling variants and aliases.
3. Inter-city routing accepts a destination city string. The current route classification compares text values rather than canonical geographic IDs.
4. Courier operating-zone polygons are stored as manually supplied JSON coordinates. The admin RPC validates a polygon but does not import administrative boundaries.
5. The live production schema query found no installed `postgis`, `postgis_topology`, or `pg_trgm` extension rows. It found existing city/zone/coverage tables, but no canonical city-boundary catalog.
6. The city admin UI is currently focused on requests in New Obour and displays a static geographic context; it is not a national city catalog.

## Automatic data source and refresh

Use OpenStreetMap administrative/place data as the initial no-license-fee source, with provenance retained for every imported feature. Prefer a maintained Egypt regional extract (for example, Geofabrik) for repeatable bulk synchronization. Use OSM administrative relations and place features only where their tags and geometry support the requested level.

- Import country, governorate, city/markaz, and district/locality levels when present in the source; do not assume every Egyptian locality has a complete official municipal polygon.
- Preserve OSM element type/ID, source timestamp, import timestamp, admin level, tags, and source/license attribution.
- Keep Arabic display names, Latin/transliterated names when available, and normalized aliases. Normalize Arabic letter variants, whitespace, tatweel, and common spelling variants for search only; never collapse distinct cities based on fuzzy text alone.
- Run a scheduled idempotent sync (weekly by default) and a manual retry control for failed imports. The schedule and import must not require a paid geocoding API.
- A new source version is staged, validated, and then atomically promoted. Keep the previous valid catalog active if an import is incomplete or invalid.

## Canonical data model

Introduce a canonical geographic catalog, subject to migration review:
- `geo_places`: stable UUID, parent UUID, country code, place type, source/admin level, canonical Arabic name, alternate names, normalized search key, source ID, active flag, source version and timestamps.
- `geo_boundaries`: place UUID, geometry, geometry type, source ID, source version, validity/quality status and import timestamps.
- `geo_place_aliases`: normalized alias, language, place UUID and provenance.
- `geo_import_runs`: source/version, started/completed times, feature counts, rejected features and error summary.
- Add nullable `city_id` / `dropoff_city_id` references to operational records only after compatibility and backfill rules are proven. Keep existing text fields temporarily for backward compatibility and display.

Use PostGIS only after verifying extension availability and the chosen geometry representation on an isolated PostgreSQL/Supabase test instance. If PostGIS is not available on the free deployment target, keep geometry in a portable GeoJSON representation and perform authoritative point-in-polygon checks in a tested service/RPC path; do not silently depend on an extension that production does not have.

## Resolution rules

1. Prefer GPS coordinates supplied by the user's device with explicit permission. Resolve by point-in-polygon against the most specific valid imported boundary.
2. If GPS is unavailable, geocode a complete address through a supported provider with its usage policy respected; store the provider and confidence.
3. If only a typed name is available, match exact canonical names/aliases. If ambiguous, ask the user to choose from the matching canonical places; never guess.
4. If no reliable boundary exists, keep the place name and mark boundary status as unavailable. Do not invent a polygon or claim city-level certainty.
5. Determine inter-city status from canonical place IDs / hierarchy and resolved coordinates, not user-entered spelling.
6. Keep user-selected service coverage separate from administrative city boundaries: a delivery company may serve only part of a city, several cities, or a corridor. Administrative boundaries must not automatically grant a provider coverage.
7. Do not expose precise customer coordinates to providers before the existing handoff/dispatch privacy gate allows it.

## Acceptance tests

- Every imported place has source provenance and a stable source identifier.
- Re-running the same source version creates no duplicates and does not change stable IDs.
- Arabic aliases resolve to the same canonical place only when unambiguous.
- GPS points inside/outside/on the edge of a polygon are tested, including boundary tolerance and invalid geometry.
- Overlapping or nested administrative polygons resolve to the most specific valid place.
- Missing/ambiguous boundaries fail closed and never invent a city.
- Delivery coverage, bus routes, city requests, and restaurant handoff use the same canonical place IDs.
- Inter-city requests require both endpoints to resolve; no text-only bypass.
- Import failure leaves the previous active catalog untouched.
- RLS and tenant isolation prevent providers from reading the full private address or unrelated coverage configuration.

## Safe rollout sequence

1. Recover and verify source schema/migration history; inspect existing free-tier capabilities.
2. Build importer and catalog in a disposable database only.
3. Import Egypt source data and produce a report of missing/invalid boundary features.
4. Add read-only city search/resolution APIs and UI autocomplete.
5. Backfill operational city IDs in a disposable copy; compare old text and new canonical resolution.
6. Convert coverage and routing logic in small compatibility migrations with regression tests.
7. Run complete migration replay, tenant-isolation, privacy, and dispatch-priority tests.
8. Request explicit approval before any production write, migration deployment, or main merge.

## Explicit exclusions

- No production schema writes or migrations in this change.
- No paid geocoding, map, or routing subscription activation.
- No fabricated boundary coordinates or hard-coded national city list.
- No automatic provider coverage activation merely because a city polygon was imported.

## First source verification (2026-12-28)

The geoBoundaries API currently exposes:
- EGY ADM1: 27 governorate-level features; source year represented 2017; source attribution lists OpenStreetMap and Wambacher.
- EGY ADM2: 365 features; canonical level description is "marakiz and aqsam"; source year represented 2020; source attribution lists OCHA ROMENA/HDX and CAPMAS.
- Both metadata records show a standardized build date of 2 November 2026. This build date is not the same as the age of the underlying boundary data.
- The ADM2 layer reports CC BY 3.0 IGO and the ADM1 layer reports ODbL 1.0. Attribution and share-alike requirements must be retained separately by layer.
- The importer uses full-resolution GeoJSON, not the simplified display copy, and preserves all original feature properties and source metadata.

Important limitation: these are useful administrative units, but they are not a guarantee of every named city, village, neighborhood, or current municipal boundary in Egypt. The source's current Arabic-name field coverage has not yet been independently measured. The importer preserves Arabic source-name attributes when present and does not fabricate Arabic translations. A separate OSM place-name/Arabic-alias supplement and a coverage-quality report are still required before claiming a complete Arabic city directory.

A successful staging run on 2026-12-28 validated 27 ADM1 and 365 ADM2 features and uploaded a temporary CI artifact. This was a data-fetch/structure validation only; it did not insert rows into any database or activate any boundary in Maaref.

## Arabic locality supplement (2026-12-28)

The first geoBoundaries ADM1/ADM2 layers contain zero Arabic source-name fields, so they cannot be treated as an Arabic city directory by themselves. A separate OpenStreetMap Overpass import was therefore added for place objects tagged as city, town, village, hamlet, suburb, or neighbourhood.

The first successful combined staging run:
- Queried 10,253 OSM place elements.
- Extracted 10,028 records with an Arabic `name:ar` or Arabic-script `name`.
- Spatially attached 9,957 localities to a containing ADM2 administrative unit using full-resolution boundary polygons.
- Kept 71 unresolved records separate; no district was guessed for them.
- Used an STRtree spatial index and Shapely 2 in CI only; this does not add a database extension or production runtime dependency.
- Retained each OSM object type/ID, coordinates, source URL, and ODbL attribution.

These are named locality points, not individual municipal boundary polygons. The city/settlement label and its containing markaz/qism are now available as distinct catalog concepts. A locality does not receive a fabricated polygon. For GPS resolution, the authoritative polygon remains the best validated administrative boundary available.

The combined workflow uploads only temporary CI artifacts (14-day retention). It does not import or activate any data in production.

## Combined catalog seed verification

The full-seed importer completed successfully on a disposable PostgreSQL 16 instance:
- 27 ADM1 governorates.
- 362 ADM2 centers/departments linked to exactly one ADM1 parent; 3 ADM2 source features were quarantined because they did not have a unique parent.
- 9,955 Arabic OSM locality points linked to an imported ADM2 parent.
- 73 OSM locality records remain unresolved and are not inserted as children.
- 10,344 place records imported into staging (27 ADM1 + 362 ADM2 + 9,955 OSM) and 389 administrative boundary records.
- Verified counts: active places = 0; invalid parent links = 0; unreviewed boundaries = 389.

The complete seed was imported only into the disposable test database. The records remain inactive and every imported boundary remains unreviewed. The database container was stopped after validation; no production database was modified.

The schema migration and regression SQL passed on a clean disposable PostgreSQL 16 instance, including Arabic normalization, Polygon/MultiPolygon containment, polygon holes, GPS-to-place resolution, Arabic search, and fail-closed behavior. The test transaction rolled back.

A final read-only production check confirmed that `geo_places`, `geo_boundaries`, `geo_place_aliases`, and `geo_import_runs` do not exist in the live project and migration `20261228120000` is not applied. No production schema or data was changed.

## واجهات اقتراح المدن — دفعة 2

- أضيف `maaref-geo-catalog.js` كمكوّن تدريجي مشترك، وربط بصفحات العميل والمندوب والإدارة والمطعم وإدارة الباص.
- يستخدم المكوّن RPC `geo_search_places('EGY', query, 15)`، ويعرض الاسم العربي ومستوى المكان، مع تنقل لوحة المفاتيح وخصائص ARIA.
- يعتمد على عميل Supabase الموجود بالفعل في الصفحة، ولا يضيف مزود خرائط أو مفتاح API أو خدمة مدفوعة.
- عند غياب RPC أو عدم تفعيل المخطط، لا يغيّر الحقول ولا يمنع النماذج؛ يعرض فقط تنبيهًا بأن كتالوج الأماكن لم يُفعّل بعد.
- يحفظ المعرّف المختار في `data-geo-place-id` بجانب نص المدينة الحالي، لذلك لم يتم تغيير عقود النماذج الحالية أو إرسال UUID إلى واجهات خلفية غير مهيأة.
- أضيفت اختبارات انحدار ثابتة للربط وإمكانية الوصول وعدم الاعتماد على مزود مدفوع، إلى Workflow اختبار PostgreSQL المنفصل.

**حدود التفعيل:** هذه الدفعة على فرع التطوير فقط. جداول `geo_places` وRPC لم تُنشر في الإنتاج، لذلك لن تظهر اقتراحات حية قبل موافقة صريحة على ترحيل المخطط واستيراد السجلات المراجعة. لم تُنفذ أي كتابة على قاعدة الإنتاج ولم يتم الدمج إلى main.

## استيراد آمن ومتكرر — دفعة 3

- أضيف `scripts/import_egypt_geo_catalog.py` لاستيراد ملف seed إلى PostgreSQL محلي/اختباري فقط.
- يمنع السكربت أي DSN لا يشير إلى loopback (`localhost` أو `127.0.0.1` أو `::1`)؛ لذلك لا يمكن توجيهه إلى مشروع Supabase بعيد أو الإنتاج.
- يربط ADM1 ثم ADM2 ثم نقاط OSM بالترتيب الصحيح، ويستخدم مفاتيح المصدر الطبيعية لتحديث السجلات دون تكرار.
- يضيف الحدود مع SHA-256، ويحفظ aliases عند الحاجة، ويسجل تشغيل الاستيراد بحالة `staged`.
- يفرض أن جميع السجلات غير نشطة، وكل الحدود `unreviewed`. التفعيل لا يتم ضمن هذا السكربت.
- تمت إضافة اختبارات تكامل على PostgreSQL 16: تكرار الاستيراد دون تكرار السجلات، ارتباط OSM بالمركز/القسم، بقاء كل السجلات غير نشطة، وRollback كامل عند فشل ربط الأب.
- GitHub Actions run `52291326841` اكتمل بنجاح؛ اختبارات واجهة الاقتراحات، ترحيل المخطط، اختبارات الحدود، واختبارات الاستيراد المتكرر كلها نجحت على قاعدة PostgreSQL مؤقتة.

**لم يحدث استيراد لبيانات الإنتاج.** اختبار الاستيراد استخدم بيانات fixture صغيرة في قاعدة مؤقتة فقط؛ ملف الـ10,349 سجلًا ما زال artifact staging منفصلًا.

## حماية تكامل حجز الباص — 2026-12-28

- تم استثناء حقول البحث عن مكان الركوب/النزول في الباص (`areaSearch`, `pickupLabel`, `dropoffLabel`) من اقتراح أسماء المدن النصي.
- هذه الحقول مرتبطة بتحديد إحداثيات GPS والبحث الجغرافي؛ اختيار اسم نصي وحده لا يكفي لإنشاء نقطة ركوب/نزول صحيحة.
- يظل بحث الباص الحالي مسؤولًا عن إرجاع الإحداثيات، بينما يقتصر autocomplete المشترك على حقول المدينة/المنطقة النصية.
- أضيف اختبار انحدار يمنع إعادة ربط autocomplete بهذه الحقول بالخطأ.



## ربط المعرّفات الجغرافية بالبيانات التشغيلية

أُضيفت Migration إضافية مستقلة باسم `20261228140000_add_backward_compatible_geo_place_references.sql`، وتضيف مراجع اختيارية إلى كتالوج الأماكن بجانب أسماء المدن والنصوص القديمة دون حذفها أو إعادة كتابتها.

الحقول المفردة التي أصبحت قابلة للربط: ملفات المستخدمين، الشركات، طلبات الخدمات، طلبات احتياج المدن، مناطق تغطية التوصيل، مواقع المندوبين، خطوط الباص، ومناطق تشغيل المندوبين. المرجع لا يقبل إلا مكانًا مصريًا نشطًا ومعتمدًا، وتظل النصوص القديمة متاحة للتوافق.

التغطيات متعددة المدن أصبحت لها جداول ربط منفصلة ومحمية بـ RLS:
- `organization_service_area_places`
- `platform_courier_service_area_places`
- `company_courier_service_area_places`
- `delivery_company_application_service_area_places`

تتم الكتابة عبر RPCs محددة الصلاحيات، مع حد أقصى 50 مكانًا لتغطيات المندوبين و100 مكان لتغطية النشاط. أضيفت واجهات ربط اختيار المكان إلى طلب العميل، وملف النشاط في لوحة الإدارة، ومناطق تغطية شركة التوصيل، وطلبات انضمام المندوبين، وملفات المندوب الحر ومندوب الشركة. إذا لم تكن Migration الجغرافيا التشغيلية مفعّلة بعد، تبقى الأسماء النصية القديمة محفوظة ولا يفشل إرسال الطلب أو حفظ الملف.

أضيف أيضًا حلّ تلقائي لمدينة المندوب من GPS: عند تحديث إحداثيات موقع المندوب، يبحث الخادم داخل الحدود النشطة والمعتمدة، ثم يحدّث `current_city` و`geo_city_place_id` معًا. إذا خرجت الإحداثيات من أي حد معتمد، يُمسح معرّف المدينة السابق واسم المدينة المرتبط به بدل الاحتفاظ بموقع قديم. لا يبدأ هذا الربط الفعلي إلا بعد اعتماد حدود المحافظة/المركز وتفعيلها. وينطبق المبدأ نفسه على عنوان تسليم الطلب: تُحل مدينة الوجهة من إحداثيات التسليم في سجل التسليم الخاص، دون الحاجة إلى إدخال اسم المدينة يدويًا، مع بقاء اختيار المدينة من القائمة متاحًا كمرجع صريح. إذا تعارض الاختيار اليدوي مع مدينة GPS المعتمدة، يرفض الخادم استبدال نتيجة GPS حتى لا يتغير مكان التسليم الصحيح.\n\nلم نربط حقول نقاط الصعود والنزول في الباص بالبحث النصي؛ تبقى إحداثيات GPS ومحطات الخط هي المرجع المكاني، ويُستخرج معرّف المدينة للمحطة تلقائيًا من إحداثياتها المعتمدة بجانب الإحداثيات الأصلية. كذلك لا يتم ملء المعرّفات تلقائيًا بالتخمين من الاسم النصي؛ الربط يحتاج اختيارًا صريحًا من الاقتراحات أو اعتمادًا لاحقًا.

## عقد اختيار معرّف المكان في الواجهات

عند اختيار اقتراح من autocomplete، يحتفظ الحقل مؤقتًا بـ `data-geo-place-id` و`data-geo-admin-level`، ويصدر حدثًا عامًا:
- `maaref:geo-place-selected` مع `inputId`, `placeId`, `adminLevel`, `displayNameAr`, `displayName`.
- إذا عدّل المستخدم النص بعد الاختيار، يُحذف المعرّف القديم ويصدر `maaref:geo-place-cleared` مع `inputId`.

هذا العقد يتيح للواجهات التقاط معرّف المكان الصحيح دون الاعتماد على الاسم المكتوب وحده، ويمنع الاحتفاظ بمعرّف قديم بعد تعديل النص. **لا يعني ذلك أن المعرف أصبح محفوظًا في قاعدة البيانات**: النماذج الحالية ما زالت ترسل أسماء المدن النصية إلى جداولها القديمة. حفظ المعرفات يتطلب Migration منفصلًا بعد مراجعة أعمدة وجداول كل قطاع، وربط الكتابة والقراءة واختبارات الرجوع للخلف؛ لا يتم أي تغيير إنتاجي قبل موافقة صريحة.

## قياس بحث المدن على كامل الكتالوج

أضيفت خطوة CI جديدة تفعّل السجلات مؤقتًا داخل معاملة PostgreSQL الاختبارية فقط، وتقيس استعلامات البادئة العربية على مجموعة مصر الكاملة، وتتحقق من أن بحث «القاه» يعيد نتائج. تنتهي الخطوة بـ `ROLLBACK`؛ لذلك لا تتغير حالة staging ولا تُنشط أي بيانات دائمة. نتائج القياس تُراجع بعد اكتمال تشغيل workflow.

## مسار الاستيراد الآمن والربط الأوسع

- أضيف `scripts/import_egypt_geo_catalog.py` لاستيراد seed إلى PostgreSQL محلي/اختباري فقط. يرفض أي DSN لا يشير إلى `localhost` أو `127.0.0.1` أو `::1`؛ لا يمكن توجيهه إلى Supabase أو مضيف بعيد.
- الاستيراد يرتب السجلات: المحافظات ADM1 ثم المراكز/الأقسام ADM2 ثم نقاط الأماكن OSM، ويربط كل مستوى بمعرّف المصدر للأب الصحيح.
- كل عمليات الإدخال داخل معاملة واحدة؛ أي سجل يتيم أو علاقة أب غير مطابقة توقف العملية وتعمل rollback. السجلات تبقى `is_active=false` والحدود `unreviewed`.
- إعادة الاستيراد تستخدم مفاتيح المصدر الطبيعية (upsert) لمنع تكرار الأماكن، مع سجل تدقيق منفصل لكل محاولة استيراد.
- أضيفت اختبارات PostgreSQL 16 لاختبار إعادة الاستيراد، بقاء السجلات غير نشطة، العلاقات الهرمية، وفشل/تراجع الاستيراد عند تغيير الأب إلى مستوى خاطئ. كذلك اختبارات تمنع DSN البعيد.
- تم توسيع الاقتراحات النصية لتشمل حقول مناطق عمل المندوب، بحث منطقة الباص، ومكان الركوب والنزول. وأضيف تحميل المكوّن إلى صفحة حجز الباص.
- تم توسيع اختبارات الواجهات لتتحقق من تحميل المكوّن في الصفحات الأساسية وصفحة الباص ومن وجود الحقول المستهدفة.

**التشغيل الفعلي:** Workflow الحالي يعيد تشغيل اختبارات الواجهة والمخطط والمستورد على PostgreSQL 16 مؤقت. لا يجري أي اتصال بقاعدة الإنتاج ولا يرفع بيانات إلى قاعدة حية.


## قوائم المناطق المعتمدة ونتائج الاختبار الموسع

أضيف RPC باسم `geo_list_active_admin_places` يعيد المحافظات والمراكز/الأقسام النشطة فقط، بحد أقصى 500 سجل وإمكانية التصفية حسب المستوى أو المحافظة الأم. لا يعيد القرى/النقاط ولا أي سجل غير نشط. لوحة إدارة الباص تستخدمه لتحديث قائمة «منطقة التشغيل» تلقائيًا، وتحتفظ بالخيارات النصية القديمة إذا كان الكتالوج غير متاح أو لم تُفعّل بياناته بعد.

اختبار التشغيل الكامل على PostgreSQL 16 المؤقت أعاد بيانات seed مصر: 10,344 مكانًا، 389 حدًا (27 محافظة و362 مركزًا/قسمًا)، و9,955 موقعًا عربيًا من OSM. ظلت جميع الأماكن غير نشطة، والحدود بحالة `unreviewed`، ولم توجد روابط أب غير صحيحة. قياس البحث بالبادئة العربية استخدم فهرس `geo_places_active_prefix_idx` بزمن تنفيذ فعلي قرابة 0.011–0.016 مللي ثانية في الاستعلام المقاس، واستعلام aliases استخدم فهرسه. القياس خاص بقاعدة الاختبار المؤقتة وليس ضمانًا لزمن الإنتاج.



## ربط مناطق تشغيل الباص بالتعريفات وخطوط السير

أضيف عمود `geo_city_place_id` إلى `bus_fare_rules` و`bus_routes` مع إبقاء `service_area` النصي للتوافق. شاشة إدارة الباص تجلب المحافظات والمراكز/الأقسام النشطة فقط من `geo_list_active_admin_places`، وتحفظ معرّف المكان مع الاسم في استدعاء ذري واحد لـ`bus_admin_upsert_fare_rule`. خط السير يرث المعرّف من التعريفة، وتحديث التعريفة يحدّث خطوطها المرتبطة.

للتوافق، بقي استدعاء RPC القديم ذي السبعة معاملات متاحًا؛ وعند تعديل سجل قديم يحافظ على معرّفه الجغرافي الحالي بدل إسقاطه. إذا لم يتوفر الكتالوج، تبقى خيارات المناطق النصية القديمة صالحة، ولا يجري اختراع معرّفات جغرافية.

اختبارات التكامل على PostgreSQL 16 المؤقت تغطي حفظ معرّف المنطقة مع التعريفة ذريًا، تعديل التعريفة، رفض المكان غير النشط، وراثة خط السير للمعرّف، والحفاظ على المعرف عبر استدعاء RPC القديم. لا يتضمن ذلك تطبيقًا على قاعدة الإنتاج أو تفعيلًا للبيانات.


## ربط تشغيل الباصات بالمكان الجغرافي

تم ربط منطقة تشغيل تعريفة الباص وخط السير وملف السائق بمعرّف `geo_city_place_id` بجانب اسم المنطقة النصي القديم. لوحة الإدارة ونموذج تسجيل السائق يحمّلان المحافظات والمراكز/الأقسام النشطة من `geo_list_active_admin_places`، مع الإبقاء على الاختيارات النصية القديمة عند تعذر الكتالوج أو عدم تفعيل البيانات.

- حفظ التعريفة ومعرّف المكان يتم في RPC واحد، مع رفض المكان غير النشط أو الاسم الذي لا يطابقه.
- خط السير يرث المنطقة ومعرّفها من التعريفة عند الإنشاء، وتحديث التعريفة يزامن الخطوط المرتبطة.
- تسجيل السائق يحفظ معرّف منطقة التشغيل مع الاسم، ويتحقق الخادم من الاعتماد والتطابق.
- مستدعو RPC القديمة ذات 7 معاملات ما زالوا مدعومين؛ عند استخدامهم يتم مسح المعرّف الجغرافي لأن الطلب القديم لا يرسل اختيارًا موثوقًا، لتجنب الاحتفاظ بمعرّف لا يطابق النص.
- حقول GPS لمحطات الباص ونقطتي الركوب والنزول لم تتحول إلى autocomplete نصي.

اختبار PostgreSQL 16 المؤقت وواجهة المستخدم اجتازا التشغيل `52303340533`، بما في ذلك ترحيل الإضافات الجغرافية واختبارات التعريفة والسائق وخط السير والتوافق مع الاستدعاءات القديمة. كل ذلك على قاعدة اختبار مؤقتة؛ لم تُكتب أي بيانات في قاعدة الإنتاج.

