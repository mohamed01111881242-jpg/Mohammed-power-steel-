-- Seed the approved catalog as planned listings only; no product is marked rentable as operational.
insert into public.commercial_product_categories
  (category_code,category_name,description,sort_order)
values
 ('real_estate','العقارات والحجوزات العقارية','إدارة العقارات والوحدات والمعاينات والوسطاء.',10),
 ('medical','الطبي والعيادات','إدارة مقدمي الرعاية والتخصصات والفروع والمواعيد؛ يتطلب مراجعة خصوصية وأمان قبل التشغيل.',20),
 ('education','التعليم والتدريب','إدارة الدورات والطلاب والمجموعات والمدرسين والحضور.',30),
 ('hospitality','الفنادق والشقق الفندقية','إدارة الغرف والوحدات والتوافر والإقامة والتشغيل.',40),
 ('venues','القاعات والمناسبات','إدارة القاعات والمواعيد والباقات والعقود.',50),
 ('beauty','الصالونات والسبا','إدارة الخدمات والموظفين ومواعيد العملاء والاشتراكات.',60),
 ('rental','تأجير السيارات والمعدات','إدارة الأصول وفترات التأجير والتسليم والاستلام.',70),
 ('sports','الأندية والملاعب','إدارة الملاعب والحجوزات والعضويات والحصص.',80),
 ('field_services','الخدمات والصيانة','إدارة طلبات العملاء والمواعيد والفنيين والزيارات.',90),
 ('commerce_delivery','المطاعم والتجارة والتوصيل','إدارة المتاجر والمنتجات والطلبات والتوصيل.',100)
on conflict(category_code) do nothing;

insert into public.commercial_products
  (category_id,product_code,product_name,short_description,description,lifecycle_status,rent_enabled,sale_enabled,sort_order)
select c.id,v.code,v.name,v.short_desc,v.description,'planned',true,true,v.sort_order
from (values
 ('real_estate_suite','نظام العقارات والحجوزات','إدارة العقارات والمعاينات والعملاء والوسطاء.','يشمل قوائم العقارات والوحدات والمعاينات والاستفسارات والعروض وسجل التفاوض وإدارة فرق الوسطاء.',10),
 ('medical_clinic_suite','نظام إدارة العيادات والمراكز الطبية','إدارة الأطباء والتخصصات والفروع والمواعيد.','يشمل الجداول والمواعيد وقوائم الانتظار والتنبيهات وأدوار الاستقبال والطبيب والإدارة. لا يُفعّل قبل مراجعة الخصوصية والأمان والامتثال.',20),
 ('education_training_suite','نظام التعليم والتدريب','إدارة الطلاب والدورات والمجموعات والمدرسين.','يشمل التسجيل والجداول والحضور والتقييمات والشهادات والتواصل مع الطلاب وأولياء الأمور.',30),
 ('hotel_booking_suite','نظام الفنادق والشقق الفندقية','إدارة الوحدات والتوافر والحجوزات والإقامة.','يشمل تقويم التوافر والأسعار الموسمية وتسجيل الدخول والخروج والتنظيف والصيانة وتقارير الإشغال.',40),
 ('venue_booking_suite','نظام القاعات والمناسبات','إدارة القاعات والمواعيد والباقات والعقود.','يشمل توافر القاعات والخدمات الإضافية والعروض والحجوزات والعقود والدفعات وسير المناسبة.',50),
 ('salon_booking_suite','نظام الصالونات ومراكز التجميل','إدارة الخدمات والموظفين وحجوزات العملاء.','يشمل مدة الخدمة وجداول الموظفين وباقات العضوية والعروض والتذكير بالمواعيد وإدارة الفروع.',60),
 ('rental_management_suite','نظام تأجير السيارات والمعدات','إدارة الأصول والحجوزات والعقود والتسليم.','يشمل التوافر وفترات التأجير والتسعير وقوائم التسليم والاستلام والصيانة والحوادث.',70),
 ('sports_facility_suite','نظام الأندية والملاعب','إدارة الملاعب والحصص والعضويات والحجوزات.','يشمل حجز الساعات والاشتراكات والمدربين والحضور والبطولات وقواعد الحجز.',80),
 ('field_service_suite','نظام شركات الخدمات والصيانة','إدارة طلبات الخدمة والفنيين والزيارات.','يشمل مناطق الخدمة والمواعيد وتوزيع الفنيين وقوائم الفحص وإثبات الإنجاز والشكاوى والتقارير.',90),
 ('on_demand_delivery_suite','نظام الطلبات والتوصيل الشامل','إدارة المتاجر والطلبات والمندوبين والتتبع.','يشمل طلب الطعام والمشتريات واطلب أي شيء وتوصيل الطرود وعروض المندوبين وتتبع الطلبات ودعم العملاء.',100)
) as v(code,name,short_desc,description,sort_order)
join public.commercial_product_categories c on c.category_code =
  case v.code
    when 'real_estate_suite' then 'real_estate'
    when 'medical_clinic_suite' then 'medical'
    when 'education_training_suite' then 'education'
    when 'hotel_booking_suite' then 'hospitality'
    when 'venue_booking_suite' then 'venues'
    when 'salon_booking_suite' then 'beauty'
    when 'rental_management_suite' then 'rental'
    when 'sports_facility_suite' then 'sports'
    when 'field_service_suite' then 'field_services'
    else 'commerce_delivery'
  end
on conflict(product_code) do nothing;

insert into public.commercial_product_addons
  (addon_code,addon_name,description,lifecycle_status)
values
 ('branded_mobile_apps','تطبيقات باسم الشركة','تطبيقات Android وiOS بهوية الشركة.', 'planned'),
 ('custom_domain_branding','الدومين والهوية الخاصة','ربط دومين الشركة وإعداد الهوية بعد التحقق.', 'planned'),
 ('maps_live_tracking','الخرائط والتتبع','خرائط ومواقع وتتبع حسب طبيعة المنتج.', 'planned'),
 ('notifications_reminders','الإشعارات والتذكير','تنبيهات داخل التطبيق ورسائل تذكير حسب القنوات المتاحة.', 'planned'),
 ('ai_assistant','المساعد الذكي','مساعدة في الردود وتنظيم سير العمل مع إشراف بشري.', 'planned'),
 ('advanced_analytics','التقارير والتحليلات المتقدمة','لوحات تحليل وتصدير تقارير.', 'planned'),
 ('crm_automation','إدارة العملاء والمتابعات','سجل العملاء والمتابعة والأتمتة.', 'planned'),
 ('staff_permissions','إدارة الموظفين والصلاحيات المتقدمة','أدوار وتفويضات وصلاحيات دقيقة.', 'planned'),
 ('digital_documents','العقود والفواتير والمستندات','إنشاء وإدارة المستندات وسجلات التعاملات.', 'planned'),
 ('external_integrations','التكاملات والتخصيصات','ربط خدمات خارجية وتنفيذ إضافات معتمدة.', 'planned')
on conflict(addon_code) do nothing;

insert into public.commercial_product_addon_links(product_id,addon_id,is_recommended)
select p.id,a.id,true
from public.commercial_products p
cross join public.commercial_product_addons a
where a.addon_code in ('branded_mobile_apps','custom_domain_branding','notifications_reminders',
                       'advanced_analytics','staff_permissions')
on conflict(product_id,addon_id) do nothing;

create or replace function public.commercial_owner_get_catalog()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare v_result jsonb;
begin
  if auth.uid() is null or not coalesce(private.is_platform_admin(),false) then
    raise exception 'Platform owner permission required';
  end if;
  select jsonb_build_object(
    'categories',coalesce((select jsonb_agg(to_jsonb(c) order by c.sort_order,c.category_name)
      from public.commercial_product_categories c),'[]'::jsonb),
    'products',coalesce((select jsonb_agg(to_jsonb(p) || jsonb_build_object(
        'category_code',c.category_code,'category_name',c.category_name,
        'features',coalesce((select jsonb_agg(to_jsonb(f) order by f.sort_order,f.feature_name)
          from public.commercial_product_features f where f.product_id=p.id),'[]'::jsonb),
        'addons',coalesce((select jsonb_agg(jsonb_build_object(
          'addon',to_jsonb(a),'is_recommended',l.is_recommended) order by a.addon_name)
          from public.commercial_product_addon_links l
          join public.commercial_product_addons a on a.id=l.addon_id
          where l.product_id=p.id),'[]'::jsonb)
      ) order by p.sort_order,p.product_name)
      from public.commercial_products p
      join public.commercial_product_categories c on c.id=p.category_id),'[]'::jsonb),
    'addons',coalesce((select jsonb_agg(to_jsonb(a) order by a.addon_name)
      from public.commercial_product_addons a),'[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$function$;

revoke all on function public.commercial_owner_get_catalog() from public,anon,authenticated;
grant execute on function public.commercial_owner_get_catalog() to authenticated;
