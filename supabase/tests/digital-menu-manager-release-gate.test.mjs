import fs from 'node:fs';
import assert from 'node:assert/strict';

const page = fs.readFileSync('digital-menu-manager.html', 'utf8');
const storefront = fs.readFileSync('storefront.html', 'utf8');
const checks = [
  ['public storefront loads the local current script with an explicit cache-busting version',
    storefront.includes('src="./storefront.js?v=20261223-3"')],
  ['authentication uses Supabase password sign-in and restores an existing session',
    page.includes("db.auth.signInWithPassword") && page.includes("db.auth.getSession")],
  ['company picker is limited to active owner/admin memberships',
    page.includes("['owner','admin'].includes(x.member_role)&&x.tenant_status==='active'")],
  ['branding writes are owner-only',
    page.includes("!dashboard?.can_manage_profile||dashboard.member_role!=='owner'")],
  ['publishing writes are owner-only and require explicit confirmation',
    page.includes("dashboard.member_role!=='owner'") && page.includes("تأكيد نشر المنيو للعامة؟")],
  ['admin role is clearly told that branding and publication remain owner-only',
    page.includes("dashboard.member_role==='admin'?'مدير الشركة'") && page.includes('حفظ هوية الشركة ونشر المنيو وإيقاف نشره متاح لمالك الشركة فقط.')],
  ['publication changes go through the authorized server RPC',
    page.includes("db.rpc('commercial_tenant_set_publication'")],
  ['branch creation is gated by the server-provided capability',
    page.includes("!branchData.can_create_branch") && page.includes("db.rpc('commercial_tenant_create_branch'")],
  ['public link and QR are derived only from saved published branding',
    page.includes("dashboard?.branding?.public_enabled&&slug") && page.includes("renderQr(liveUrl)")],
  ['QR export and print controls are disabled unless a published URL exists',
    page.includes("$('downloadQr').disabled=!ready") && page.includes("$('printQr').disabled=!ready")],
  ['tenant add-on catalog and request history use the reviewed server RPCs',
    page.includes("commercial_tenant_list_addon_catalog") && page.includes("commercial_tenant_list_addon_requests")],
  ['add-on requests use a fresh idempotency key and do not activate a license in the browser',
    page.includes("p_idempotency_key:crypto.randomUUID()") && page.includes("commercial_tenant_submit_addon_request") && !page.includes("commercial_owner_issue_license")],
  ['add-on catalog network failures do not block the core company manager',
    page.includes('باقي لوحة المنيو تعمل بشكل مستقل') && page.includes('catch(e){catalog.innerHTML=')],
  ['an empty add-on catalog is explained without inventing plans or prices',
    page.includes('لا توجد إضافات اختيارية مطروحة حاليًا من معارف') && page.includes('لن نعرض أسعارًا أو مزايا غير معتمدة')],
  ['the manager does not simulate licenses or addons in browser storage',
    !/localStorage|sessionStorage/.test(page) && page.includes("هذه الصفحة لا تغيّر التراخيص أو الصلاحيات")],
  ['the page does not claim electronic payment or secure atomic checkout is ready',
    page.includes("إتمام الطلب الآمن من الخادم ما زالت خطوات منفصلة قبل إعلان المنتج جاهزًا للبيع")],
];

for (const [label, passed] of checks) {
  console.log(`${passed ? 'PASS' : 'FAIL'}: ${label}`);
  assert.ok(passed, label);
}
console.log(`Passed ${checks.length} digital-menu manager release-gate checks.`);
