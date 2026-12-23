import fs from 'node:fs';
import { spawnSync } from 'node:child_process';
import path from 'node:path';

const requiredFiles = [
  'commercial-sports-founder-activation-preview.html',
  'commercial-sports-founder-review-preview.html',
  'commercial-sports-league-operations-preview.html',
  'commercial-youth-sports-hub-preview.html',
  'commercial-youth-sports-roles-preview.html',
  'commercial-youth-sports-store-preview.html',
  'sports-company-dashboard-preview.html',
  'sports-customer-booking-preview.html',
  'sports-customer-hub-preview.html',
  'sports-league-management-preview.html',
  'sports-team-captain-preview.html',
  'sports-team-open-play-preview.html',
  'sports-scout-admin-preview.html',
  'sports-scout-portal-preview.html',
  'commercial-booking-engine-preview.html',
  'commercial-medical-pharmacy-operations-preview.html',
  'docs/maaref-medical-product-implementation-and-test-spec.md',
  'commercial-salon-operations-preview.html',
  'docs/maaref-salon-implementation-and-test-spec.md',
  'commercial-property-hotel-venue-rental-preview.html',
  'commercial-transport-education-contractors-preview.html',
  'commercial-on-demand-delivery-preview.html',
  'commercial-delivery-batch-preview.html',
  'docs/commercial-on-demand-delivery-spec.md',
  'bus.html',
  'bus-admin.html',
  'bus-routes-admin.html',
  'restaurant.html',
  'restaurant-checkout.html',
  'digital-menu-manager.html',
  'storefront.js',
  'commercial-tenant-control-preview.html',
  'commercial-product-showcase.html',
  'commercial-admin-preview.html',
];

const missing = requiredFiles.filter((file) => !fs.existsSync(path.resolve(file)));
if (missing.length) {
  console.error('Deferred-service preservation failed. Missing files:');
  for (const file of missing) console.error(` - ${file}`);
  process.exit(1);
}

const tenantControl = fs.readFileSync('commercial-tenant-control-preview.html', 'utf8');
const requiredCatalogKeys = [
  'id="booking"', 'id="delivery"', 'id="menu"', 'id="restaurantOps"',
  'id="medicalProduct"', 'id="pharmacyProduct"', 'id="salonProduct"',
  'id="sportsProduct"', 'id="propertyProduct"', 'id="hotelProduct"',
  'id="venueProduct"', 'id="rentalProduct"', 'id="transportProduct"',
  'id="educationProduct"',
];
const missingKeys = requiredCatalogKeys.filter((key) => !tenantControl.includes(key));
if (missingKeys.length) {
  console.error('Deferred-service catalog protection failed. Missing keys:');
  for (const key of missingKeys) console.error(` - ${key}`);
  process.exit(1);
}

console.log(`Deferred-service preservation passed: ${requiredFiles.length} files and ${requiredCatalogKeys.length} catalog keys verified.`);

const linkCheckedPages = [
  'commercial-product-showcase.html',
  'commercial-admin-preview.html',
  'commercial-owner-command-center-preview.html',
  'commercial-tenant-control-preview.html',
];
const missingLinks = [];
for (const sourceFile of linkCheckedPages) {
  const html = fs.readFileSync(sourceFile, 'utf8');
  const hrefs = [...html.matchAll(/\bhref\s*=\s*["']([^"'#][^"']*)["']/gi)].map((match) => match[1]);
  for (const href of hrefs) {
    if (/^(?:[a-z]+:|\/\/)/i.test(href) || /[{}$]/.test(href)) continue;
    const target = href.split(/[?#]/)[0].replace(/^\.\//, '');
    if (!target) continue;
    const resolved = path.posix.normalize(path.posix.join(path.posix.dirname(sourceFile), target));
    if (!fs.existsSync(path.resolve(resolved))) missingLinks.push(sourceFile + ' -> ' + href);
  }
}
if (missingLinks.length) {
  console.error('Commercial navigation contains broken local links:');
  for (const link of missingLinks) console.error(' - ' + link);
  process.exit(1);
}
console.log('Commercial navigation links passed: ' + linkCheckedPages.length + ' admin/showcase pages scanned.');

const ownerAdmin = fs.readFileSync('commercial-admin-preview.html', 'utf8');
if (!ownerAdmin.includes("status=cgState[id]||'deferred'") ||
    !ownerAdmin.includes("[n,cgState[key+'_'+i]||'deferred']")) {
  console.error('Owner catalog must keep unapproved features deferred by default.');
  process.exit(1);
}
const showcase = fs.readFileSync('commercial-product-showcase.html', 'utf8');
if (!showcase.includes('قيد الاختبار')) {
  console.error('Digital menu showcase must not imply commercial readiness.');
  process.exit(1);
}
console.log('Commercial activation defaults passed: unapproved features deferred and menu status clearly under test.');

const tenantControlHtml = fs.readFileSync('commercial-tenant-control-preview.html', 'utf8');
if (!tenantControlHtml.includes("const medicalState=()=>Object.fromEntries(MEDICAL_FEATURES.map(([id])=>[id,'deferred']))") ||
    !tenantControlHtml.includes("Object.fromEntries(features.map(([id])=>[id,'deferred']))")) {
  console.error('Tenant feature selectors must default to deferred, including medical and generic role feature pickers.');
  process.exit(1);
}
const productStudio = fs.readFileSync('commercial-product-studio.html', 'utf8');
if (!productStudio.includes("const status='pending_owner'") ||
    productStudio.includes("p.status='pilot';const status=") ||
    productStudio.includes("if(decision==='approved')x.after.status='active'") ||
    !productStudio.includes("p.status==='deferred'?'deferred'") ||
    !productStudio.includes("p.status==='not_included'?'not_included'") ||
    !productStudio.includes("p.status==='pilot'?'pilot'")) {
  console.error('License approval must preserve the owner-selected license and entitlement state; approval workflow must not silently activate it.');
  process.exit(1);
}
const entitlementRows = productStudio.split('<select data-entitlement=').slice(1).map(part => '<select data-entitlement=' + part.split('</select>')[0] + '</select>');
if (entitlementRows.length < 6 || entitlementRows.some(row => !/value="deferred" selected/.test(row))) {
  console.error('All license entitlement selectors must default to deferred.');
  process.exit(1);
}
console.log('Product lifecycle safeguards passed: preview feature defaults deferred; license approval preserves selected status; entitlement defaults deferred.');

if (!tenantControlHtml.includes("billingCycle,status:'draft',invoiceState:'not_issued'")) {
  console.error('A locally created tenant must not appear financially active or invoiced before license approval.');
  process.exit(1);
}
console.log('Pre-approval finance preview remains draft and does not imply an issued invoice.');

const ownerCommandCenter = fs.readFileSync('commercial-owner-command-center-preview.html', 'utf8');
if (!productStudio.includes('غير متصل بقاعدة البيانات') ||
    !productStudio.includes('لا يصدر ترخيصًا حقيقيًا') ||
    !productStudio.includes("mode:'local-preview'") ||
    !productStudio.includes("localStorage.getItem('maaref_license_drafts_v1')") ||
    productStudio.includes('createClient(') || productStudio.includes('.rpc(')) {
  console.error('Product studio must remain clearly labeled as local preview until connected to the commercial licensing RPCs.');
  process.exit(1);
}
if (!ownerCommandCenter.includes('commercial_owner_dashboard') ||
    !ownerCommandCenter.includes('maaref-owner-license-registry-v1') ||
    ownerCommandCenter.includes('commercial_owner_issue_license(')) {
  console.error('Owner command center live dashboard and local-only license workspace boundary changed; re-audit before claiming live licensing.');
  process.exit(1);
}
console.log('Backend boundary passed: owner dashboard is connected, while product/license workspaces remain explicitly local preview.');
if (!ownerCommandCenter.includes('function renderLiveProductCatalog(products)') ||
    !ownerCommandCenter.includes('renderLiveProductCatalog(dashboardData.products)') ||
    !ownerCommandCenter.includes('commercial_owner_plan_entitlements') ||
    !ownerCommandCenter.includes('ownerProductsReadOnlyCatalog') ||
    !ownerCommandCenter.includes('production-read-only') ||
    ownerCommandCenter.includes('commercial_owner_create_product_plan(') ||
    ownerCommandCenter.includes('commercial_owner_set_plan_entitlement(') ||
    ownerCommandCenter.includes('commercial_owner_set_product_lifecycle(')) {
  console.error('Owner product catalog must render live production products/plans and read entitlements only; no catalog mutation RPCs may be wired in this read-only phase.');
  process.exit(1);
}
console.log('Live commercial catalog passed: production product/plan rendering and entitlement inspection are read-only; no write RPCs are wired.');
const ownerModuleScripts = [...ownerCommandCenter.matchAll(/<script\s+type=["']module["'][^>]*>([\s\S]*?)<\/script>/gi)];
if (!ownerModuleScripts.length) {
  console.error('Owner command center module script was not found for syntax validation.');
  process.exit(1);
}
for (let index = 0; index < ownerModuleScripts.length; index++) {
  const checked = spawnSync(process.execPath, ['--check', '--input-type=module'], {
    input: ownerModuleScripts[index][1], encoding: 'utf8'
  });
  if (checked.status !== 0) {
    console.error('Owner command center module syntax check failed:');
    console.error(checked.stderr || checked.stdout || 'Unknown Node syntax error');
    process.exit(1);
  }
}
console.log('Owner command center module JavaScript syntax passed: ' + ownerModuleScripts.length + ' module script(s).');



const entitlementAuditPath = 'docs/digital-menu-entitlement-enforcement-audit-20261223.md';
if (!fs.existsSync(entitlementAuditPath)) {
  console.error('Digital menu entitlement enforcement audit is missing.');
  process.exit(1);
}
const entitlementAudit = fs.readFileSync(entitlementAuditPath, 'utf8');
for (const marker of [
  'Verified server-side enforcement',
  'commercial_tenant_set_publication',
  'commercial_public_tenant_storefront',
  'commercial_tenant_create_branch',
  'menu.qr_advanced',
  'menu.loyalty',
  'menu.promotions',
  'menu.marketplace',
  'menu.ai_assistant',
  'menu.group_orders',
  'add-on request/review/approval/entitlement lifecycle',
  'No production changes were made'
]) {
  if (!entitlementAudit.includes(marker)) {
    console.error('Digital menu entitlement audit is incomplete; missing: ' + marker);
    process.exit(1);
  }
}
const menuManager = fs.readFileSync('digital-menu-manager.html', 'utf8');
if (!menuManager.includes("db.rpc('commercial_tenant_branch_dashboard'") ||
    !menuManager.includes("db.rpc('commercial_tenant_create_branch'") ||
    !menuManager.includes('branchData.branch_limit') ||
    !menuManager.includes('branchData.can_create_branch') ||
    !menuManager.includes('dashboard?.branding?.public_enabled') ||
    !menuManager.includes("db.rpc('commercial_tenant_set_publication'")) {
  console.error('Digital menu manager must use server-backed branch quota and publication contracts.');
  process.exit(1);
}
for (const unimplementedFeature of [
  'menu.qr_advanced', 'menu.loyalty', 'menu.promotions', 'menu.marketplace',
  'tenant.view_reports', 'menu.ai_assistant', 'menu.group_orders', 'staff.max'
]) {
  if (menuManager.includes(unimplementedFeature)) {
    console.error('Unverified optional entitlement must not be exposed as an implemented tenant control: ' + unimplementedFeature);
    process.exit(1);
  }
}
console.log('Digital menu entitlement boundary passed: branch quotas/publication use server RPCs; unimplemented add-ons are not presented as active controls.');

const branchMigration = fs.readFileSync('supabase/migrations/20261217400000_commercial_tenant_restaurant_branches.sql', 'utf8');
const branchSqlContract = fs.readFileSync('supabase/tests/commercial-tenant-restaurant-branch-checks.sql', 'utf8');
if (!branchMigration.includes("commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_restaurants')") ||
    !branchMigration.includes("commercial_scope_access_allowed('tenant',p_tenant_id,'tenant.manage_branches')") ||
    !branchSqlContract.includes("v_def not like '%tenant.manage_branches%'") ||
    !entitlementAudit.includes('Production drift / release blocker')) {
  console.error('Branch permission contract must retain both delegated permissions and explicitly track the production drift release blocker.');
  process.exit(1);
}
console.log('Branch permission source contract passed: both capabilities are required in migration/tests; live production drift remains documented as blocked.');

const branchHardeningMigration = fs.readFileSync('supabase/migrations/20261223130000_reassert_tenant_branch_dual_permissions.sql', 'utf8');
const licenseHardeningMigration = fs.readFileSync('supabase/migrations/20261223140000_harden_commercial_license_issuance.sql', 'utf8');
const releaseHardeningChecks = fs.readFileSync('supabase/tests/commercial-license-and-branch-release-hardening-checks.sql', 'utf8');
const migrationHistoryAudit = fs.readFileSync('docs/commercial-production-migration-history-audit-20261223.md', 'utf8');
for (const [label, source, markers] of [
  ['branch permission reassertion', branchHardeningMigration, ['tenant.manage_restaurants','tenant.manage_branches','for update']],
  ['license issuance hardening', licenseHardeningMigration, ['company must be pending or active before license issuance','pending company can receive only a pending license','contract_snapshot_version','plan_list_price','purchased_price','commercial.audit_log']],
  ['isolated release hardening checks', releaseHardeningChecks, ['commercial_owner_issue_license','commercial_tenant_create_branch','contract_snapshot_version','tenant.manage_branches']],
  ['production migration provenance audit', migrationHistoryAudit, ['415','20261219195128','0 recorded applied versions','Do not mark branch migrations as applied']]
]) {
  for (const marker of markers) {
    if (!source.includes(marker)) {
      console.error('Commercial release hardening artifact is incomplete: ' + label + ' missing ' + marker);
      process.exit(1);
    }
  }
}
console.log('Commercial release hardening artifacts passed: dual branch permissions, tenant-state/license snapshot guards, isolated checks and migration provenance are present.');
