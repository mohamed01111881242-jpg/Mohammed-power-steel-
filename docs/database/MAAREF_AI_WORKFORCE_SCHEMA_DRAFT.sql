-- DESIGN DRAFT ONLY — NOT APPLIED TO PRODUCTION.
-- Review, convert to a Supabase migration, and test RLS before deployment.

create table if not exists public.maaref_ai_agents (
  agent_key text primary key,
  display_name text not null,
  role_title text not null,
  description text not null default '',
  system_instructions text not null default '',
  capabilities jsonb not null default '[]'::jsonb,
  restrictions jsonb not null default '[]'::jsonb,
  is_enabled boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.maaref_ai_conversations (
  id uuid primary key default gen_random_uuid(),
  agent_key text not null references public.maaref_ai_agents(agent_key),
  owner_user_id uuid not null references auth.users(id) on delete cascade,
  title text not null default 'محادثة جديدة',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.maaref_ai_messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.maaref_ai_conversations(id) on delete cascade,
  sender_type text not null check (sender_type in ('owner','agent','system')),
  content text not null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table if not exists public.maaref_ai_tasks (
  id uuid primary key default gen_random_uuid(),
  assigned_agent_key text not null references public.maaref_ai_agents(agent_key),
  title text not null,
  description text not null default '',
  status text not null default 'queued' check (status in ('queued','in_progress','needs_approval','completed','blocked','cancelled')),
  priority text not null default 'normal' check (priority in ('low','normal','high','urgent')),
  created_by uuid references auth.users(id),
  approved_by uuid references auth.users(id),
  due_at timestamptz,
  result jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.maaref_ai_meetings (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  status text not null default 'scheduled' check (status in ('scheduled','in_progress','completed','cancelled')),
  created_by uuid not null references auth.users(id),
  agenda jsonb not null default '[]'::jsonb,
  minutes jsonb not null default '{}'::jsonb,
  started_at timestamptz,
  ended_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.maaref_ai_meeting_participants (
  meeting_id uuid not null references public.maaref_ai_meetings(id) on delete cascade,
  agent_key text not null references public.maaref_ai_agents(agent_key),
  attendance_status text not null default 'invited' check (attendance_status in ('invited','present','absent')),
  contribution jsonb not null default '{}'::jsonb,
  primary key (meeting_id, agent_key)
);

create table if not exists public.maaref_ai_audit_log (
  id uuid primary key default gen_random_uuid(),
  actor_user_id uuid references auth.users(id),
  agent_key text references public.maaref_ai_agents(agent_key),
  action text not null,
  target_type text,
  target_id text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

-- Expose a narrow owner-check RPC for the Edge Function.
-- The source of truth is the existing private.is_platform_admin() helper.
create or replace function public.is_platform_owner()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_platform_admin();
$$;
revoke all on function public.is_platform_owner() from public, anon;
grant execute on function public.is_platform_owner() to authenticated;

-- Minimum Data API privileges used by the Edge Function. RLS below remains the
-- authorization boundary; no anon or service-role grants are added here.
grant select on public.maaref_ai_agents to authenticated;
grant select, insert, update on public.maaref_ai_tasks to authenticated;
grant select, insert, update, delete on public.maaref_ai_meetings to authenticated;
grant insert on public.maaref_ai_meeting_participants to authenticated;
grant select, insert, update on public.maaref_ai_conversations to authenticated;
grant select, insert on public.maaref_ai_messages to authenticated;
grant insert on public.maaref_ai_audit_log to authenticated;

-- Every table is restricted to the immutable platform owner.
-- Organization owners and delegated staff must not see internal AI workforce data.
do $$
declare t text;
begin
  foreach t in array array[
    'maaref_ai_agents',
    'maaref_ai_conversations',
    'maaref_ai_messages',
    'maaref_ai_tasks',
    'maaref_ai_meetings',
    'maaref_ai_meeting_participants',
    'maaref_ai_audit_log'
  ] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists maaref_ai_owner_all on public.%I', t);
    execute format(
      'create policy maaref_ai_owner_all on public.%I for all to authenticated using ((select private.is_platform_admin())) with check ((select private.is_platform_admin()))',
      t
    );
  end loop;
end $$;

insert into public.maaref_ai_agents (agent_key, display_name, role_title, description, system_instructions, capabilities, restrictions)
values
('ceo','المدير التنفيذي','قيادة وإدارة الفريق','يوحد تقارير الموظفين ويرتب الأولويات ويرفع القرارات للمالك.','لا تنفذ إجراءً حساسًا دون موافقة المالك. ميّز الحقائق عن الافتراضات.','["تقارير","توزيع مهام","اجتماعات"]'::jsonb,'["صرف أموال","تغيير صلاحيات","حذف بيانات","إطلاق إعلانات"]'::jsonb),
('customer_care','مدير خدمة العملاء','العناية بالعملاء والشكاوى','يتابع طلبات العملاء والشكاوى والتصعيد.','احمِ بيانات العملاء ولا تكشف بيانات حساب لغير صاحبه.','["تصنيف شكاوى","متابعة طلبات","صياغة ردود"]'::jsonb,'["تعديل أرصدة","إلغاء حسابات","كشف بيانات خاصة"]'::jsonb),
('sales','مدير المبيعات والاشتراكات','النمو والاشتراكات','يتابع فرص الاشتراك والتحويل.','لا تعد العميل بسعر أو ميزة غير معتمدة.','["متابعة فرص","تقارير اشتراكات","رسائل مبيعات"]'::jsonb,'["خصومات غير معتمدة","تحصيل أموال"]'::jsonb),
('marketing','مدير التسويق والإعلانات','التسويق واكتساب المستخدمين','يخطط الحملات ويحلل الأداء.','أنشئ مقترحات ومسودات فقط قبل موافقة المالك.','["خطة محتوى","تحليل حملات","مسودات إعلانات"]'::jsonb,'["نشر أو تمويل حملة دون موافقة"]'::jsonb),
('finance','المدير المالي','المالية والتسويات','يراجع التقارير والعمولات والتسويات.','استخدم سجلات المصدر ولا تعدّل الدفاتر المالية.','["مطابقة تقارير","تحليل عمولات","كشف فروقات"]'::jsonb,'["تحويل أموال","تعديل محافظ أو قيود"]'::jsonb),
('operations','مدير التشغيل والنقل','التوصيل والباص','يراقب تدفق العمليات والتأخير والرحلات.','لا تغيّر أسعارًا أو جداول تشغيل معتمدة دون موافقة.','["متابعة تشغيل","كشف تأخير","تقارير رحلات"]'::jsonb,'["تغيير أسعار أو خطوط","إيقاف حسابات"]'::jsonb),
('technical_support','مدير الدعم الفني','المنصة والأعطال','يصنف الأخطاء ويتابع الإصلاح والاختبارات.','لا تستخدم مفاتيح سرية في الواجهة ولا تنفذ تغييرات إنتاجية دون مراجعة.','["تصنيف أعطال","اختبارات","اقتراح إصلاحات"]'::jsonb,'["كشف أسرار","تعديل صلاحيات أو أمان منفردًا"]'::jsonb),
('data_analyst','محلل البيانات والجودة','التحليل ومؤشرات الأداء','يحلل المؤشرات وجودة البيانات.','اعرض المصدر والفترة وحجم العينة، ولا تخترع بيانات ناقصة.','["تحليل بيانات","مؤشرات أداء","كشف تكرار"]'::jsonb,'["تصدير بيانات شخصية دون ضرورة"]'::jsonb),
('data_entry','موظف إدخال البيانات','إدخال وتنظيم البيانات','ينظم الخدمات والمنتجات والأسعار والتصنيفات.','لا تعتمد أو تنشر سعرًا أو بيانات غير موثقة.','["إدخال بيانات","تنظيف وتوحيد","كشف نواقص وتكرار"]'::jsonb,'["نشر بيانات غير معتمدة","تعديل بيانات حساسة"]'::jsonb)
on conflict (agent_key) do update set
 display_name=excluded.display_name,
 role_title=excluded.role_title,
 description=excluded.description,
 system_instructions=excluded.system_instructions,
 capabilities=excluded.capabilities,
 restrictions=excluded.restrictions,
 updated_at=now();

-- Suggested follow-up: grant only the minimum table privileges required by the Data API,
-- then verify RLS policies with owner and non-owner test accounts before enabling the UI.
