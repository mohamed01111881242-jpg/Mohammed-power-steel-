import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { resolve, sep } from "node:path";
import { spawnSync } from "node:child_process";
import { chromium } from "playwright";

const { API_URL, ANON_KEY, SERVICE_ROLE_KEY, DB_URL } = process.env;
for (const [key, value] of Object.entries({ API_URL, ANON_KEY, SERVICE_ROLE_KEY, DB_URL })) assert.ok(value, `Missing ${key}`);
assert.match(API_URL, /^http:\/\/(localhost|127\.0\.0\.1):54321$/i, "Refusing non-local API");
assert.match(DB_URL, /^(postgres(ql)?:\/\/)(postgres|[^@]+)@?(127\.0\.0\.1|localhost):54322\//i, "Refusing non-local DB");

async function api(path, { method = "GET", key = ANON_KEY, bearer = key, body } = {}) {
  return fetch(`${API_URL}${path}`, {
    method, headers: { apikey: key, Authorization: `Bearer ${bearer}`, ...(body ? { "Content-Type": "application/json" } : {}) },
    ...(body ? { body: JSON.stringify(body) } : {}),
  });
}
async function createUser(role, suffix) {
  const email = `owner-browser-${role}-${suffix}@maaref.test`;
  const password = `Browser-${randomUUID()}-Z8!`;
  const created = await api("/auth/v1/admin/users", { method: "POST", key: SERVICE_ROLE_KEY, bearer: SERVICE_ROLE_KEY, body: { email, password, email_confirm: true } });
  const user = await created.json();
  assert.equal(created.status, 200, `Create ${role}: ${JSON.stringify(user)}`);
  const login = await api("/auth/v1/token?grant_type=password", { method: "POST", body: { email, password } });
  const session = await login.json();
  assert.equal(login.status, 200, `Login ${role}: ${JSON.stringify(session)}`);
  return { id: user.id, email, token: session.access_token };
}
function psql(sql) {
  const r = spawnSync("psql", [DB_URL, "-X", "-At", "-v", "ON_ERROR_STOP=1", "-c", sql], { encoding: "utf8" });
  if (r.status !== 0) throw new Error(r.stderr || r.stdout);
  return r.stdout.trim();
}
async function deleteUser(id) {
  if (!id) return;
  const r = await api(`/auth/v1/admin/users/${id}`, { method: "DELETE", key: SERVICE_ROLE_KEY, bearer: SERVICE_ROLE_KEY });
  if (![200, 204].includes(r.status)) process.stderr.write(`WARN cleanup user ${id}: HTTP ${r.status}\n`);
}

const suffix = randomUUID().slice(0, 10);
let owner, nonOwner, server, browser;
const productId = randomUUID();
const productCode = `browser_write_${randomUUID().slice(0, 8)}`;
const planCode = `browser_plan_${randomUUID().slice(0, 8)}`;
const catalogProductId = randomUUID();
const catalogPlanId = randomUUID();
const inactivePlanId = randomUUID();
const catalogResellerId = randomUUID();
const ineligibleResellerId = randomUUID();
const catalogProductCode = `browser_catalog_${randomUUID().slice(0, 8)}`;
const catalogPlanCode = `browser_catalog_plan_${randomUUID().slice(0, 8)}`;
let runtime;
const root = resolve(".");
try {
  owner = await createUser("owner", suffix);
  nonOwner = await createUser("nonowner", suffix);
  psql(`insert into public.platform_admins(user_id, note) values ('${owner.id}'::uuid, 'disposable browser integration test') on conflict (user_id) do nothing;`);
  psql(`insert into commercial.products(id,code,name,description,product_kind,lifecycle_status) values ('${productId}','${productCode}','Browser Write Fixture','Disposable browser mutation fixture','module','in_development');
    insert into commercial.products(id,code,name,description,product_kind,lifecycle_status) values ('${catalogProductId}','${catalogProductCode}','Browser Catalog Product','Disposable catalog choice fixture','module','pilot');
    insert into commercial.product_plans(id,product_id,code,name,currency,price,billing_period,is_active) values ('${catalogPlanId}','${catalogProductId}','${catalogPlanCode}','Browser Trial Plan','EGP',0,'monthly',true);
    insert into commercial.product_plans(id,product_id,code,name,currency,price,billing_period,is_active) values ('${inactivePlanId}','${catalogProductId}','inactive_${catalogPlanCode}','Inactive Browser Plan','EGP',50,'monthly',false);
    insert into commercial.resellers(id,owner_user_id,legal_name,status,collection_mode,contract_starts_at,contract_ends_at) values ('${catalogResellerId}','${owner.id}','Browser Reseller Fixture','active','central',now()-interval '1 day',now()+interval '1 year');
    insert into commercial.resellers(id,owner_user_id,legal_name,status,collection_mode,contract_starts_at,contract_ends_at) values ('${ineligibleResellerId}','${owner.id}','Expired Pending Reseller Fixture','pending','central',now()-interval '2 days',now()-interval '1 day');
    insert into commercial.reseller_product_grants(reseller_id,product_id,max_business_tenants,granted_by,valid_from,valid_until) values ('${catalogResellerId}','${catalogProductId}',10,'${owner.id}',now()-interval '1 day',now()+interval '1 year');`);

  server = createServer(async (req, res) => {
    if (req.url === "/__test/runtime") {
      res.writeHead(200, { "content-type": "application/json", "cache-control": "no-store" });
      res.end(JSON.stringify(runtime));
      return;
    }
    const route = decodeURIComponent(req.url.split("?")[0]);
    const rel = route === "/" ? "supabase/tests/owner-read-browser-fixture.html"
      : route === "/owner-preview" ? "commercial-owner-command-center-preview.html"
      : route.startsWith("/tests/") ? `supabase${route}`
      : route.replace(/^\//, "");
    const path = resolve(root, rel);
    if (!path.startsWith(root + sep)) { res.writeHead(403); res.end(); return; }
    try {
      let body = await readFile(path);
      if (route === "/owner-preview") {
        body = Buffer.from(body.toString("utf8").replace("</head>", '<script type="module" src="/tests/owner-preview-browser-entry.mjs"></script></head>'));
      }
      res.writeHead(200, { "content-type": path.endsWith(".mjs") ? "text/javascript" : "text/html", "cache-control": "no-store" });
      res.end(body);
    } catch { res.writeHead(404); res.end("Not found"); }
  });
  await new Promise((resolveListen) => server.listen(4173, "127.0.0.1", resolveListen));
  browser = await chromium.launch({ headless: true });
  const page = await browser.newPage();
  const browserErrors = [];
  page.on("pageerror", (error) => browserErrors.push("pageerror: " + error.message));
  page.on("console", (message) => { if (message.type() === "error") browserErrors.push("console: " + message.text()); });
  // The production auth module must see the isolated-test marker before any module scripts execute.
  // This bypass is restricted to this local test page; the public page receives no test runtime.
  await page.addInitScript(() => { window.MAAREF_OWNER_TEST_RUNTIME = { isIsolatedTestRuntime: true }; });
  runtime = { apiUrl: API_URL, anonKey: ANON_KEY, accessToken: owner.token, userId: owner.id, productId, isIsolatedTestRuntime: true };
  await page.goto("http://127.0.0.1:4173/");
  for (const key of ["dashboard", "directory", "accessTargets", "finance", "support"]) {
    await page.locator(`#ownerLiveLoad-${key}`).click();
    await page.waitForFunction((id) => document.getElementById(id)?.dataset.loaded === "true", `ownerLiveResult-${key}`);
    console.log(`PASS browser owner read: ${key}`);
  }
  assert.match(await page.locator("#ownerLiveStatus").textContent(), /بنجاح/);

  // Exercise the actual 320 KB owner command-center page, not only the small fixture.
  runtime = { ...runtime, accessToken: owner.token, userId: owner.id };
  await page.goto("http://127.0.0.1:4173/owner-preview");
  for (const key of ["dashboard", "directory", "accessTargets", "finance", "support"]) {
    await page.locator(`#ownerLiveLoad-${key}`).click();
    await page.waitForFunction((id) => document.getElementById(id)?.dataset.loaded === "true", `ownerLiveResult-${key}`);
    console.log(`PASS actual owner dashboard read: ${key}`);
  }
  assert.match(await page.locator("#ownerLiveStatus").textContent(), /بنجاح/);

  // Open the companies navigation group before selecting its hidden child page.
  const companiesGroup = page.locator('#nav details.nav-group').filter({ hasText: '2 · إدارة الشركات والفروع' });
  if (!(await companiesGroup.evaluate((el) => el.open))) await companiesGroup.locator('summary').click();
  await page.locator('#nav button[data-page="companies"]').click();
  await page.waitForFunction(() => document.getElementById("page-companies")?.classList.contains("active"));
  // Exercise the seven-step company wizard and make its non-production blockers explicit.
  await page.locator("#cwAdd").click();
  const resellerOptionDiagnostics = await page.locator('#cwWizardBody [data-cw-field="parent"] option').evaluateAll(options => options.map(o => ({text:o.textContent,disabled:o.disabled})));
  const ineligibleResellerOption = resellerOptionDiagnostics.find(o => o.text.includes("Expired Pending Reseller Fixture"));
  assert.ok(ineligibleResellerOption?.disabled && ineligibleResellerOption.text.includes("غير مؤهل") && ineligibleResellerOption.text.includes("حالة الموزع ليست نشطة"),
    "Inactive or expired resellers must be disabled with explicit eligibility reasons.");
  const fillWizardField = async (key, value) => {
    const field = page.locator('#cwWizardBody [data-cw-field="' + key + '"]');
    if (await field.evaluate((el) => el.tagName === "SELECT")) await field.selectOption({ label: value });
    else await field.fill(value);
  };
  await fillWizardField("name", "شركة اختبار مراجعة المعالج");
  await fillWizardField("legalName", "شركة اختبار قانونية");
  await fillWizardField("type", "شركة تابعة لموزع");
  await fillWizardField("parent", "Browser Reseller Fixture");
  await fillWizardField("manager", "مسؤول الاختبار");
  await fillWizardField("ownerAccountEmail", "wizard-owner@maaref.test");
  await fillWizardField("contactEmail", "public-contact@maaref.test");
  await fillWizardField("phone", "01000000000");
  await fillWizardField("taxId", "TEST-TAX-001");
  await page.locator("#cwWizardNext").click();
  await fillWizardField("activity", "مطاعم وكافيهات");
  await fillWizardField("serviceDescription", "اختبار مراجعة بيانات النشاط");
  await fillWizardField("customerType", "أفراد وشركات");
  await page.locator("#cwWizardNext").click();
  await fillWizardField("country", "مصر");
  await fillWizardField("governorate", "القاهرة");
  await fillWizardField("city", "القاهرة");
  await fillWizardField("district", "اختبار");
  await fillWizardField("address", "عنوان اختبار محلي");
  await fillWizardField("coverage", "نطاق اختبار");
  await fillWizardField("mapLink", "https://maps.example.test/location");
  await page.locator("#cwWizardNext").click();
  await fillWizardField("brandName", "علامة اختبار");
  await fillWizardField("logoUrl", "https://example.test/logo.png");
  await page.locator("#cwWizardNext").click();
  await page.locator("#cwWizardNext").click();
  const productOptionDiagnostics = await page.locator('#cwWizardBody [data-cw-field="product"] option').evaluateAll(options => options.map(o => ({text:o.textContent,disabled:o.disabled})));
  const ineligibleProductOption = productOptionDiagnostics.find(o => o.text.includes("Browser Write Fixture"));
  assert.ok(ineligibleProductOption?.disabled && ineligibleProductOption.text.includes("غير مؤهل") && ineligibleProductOption.text.includes("لا توجد منحة"),
    "Products without a valid lifecycle state or reseller grant must be disabled with reasons.");
  await fillWizardField("product", "Browser Catalog Product — pilot");
  const selectedProductState = await page.evaluate(() => ({productId:JSON.parse(localStorage.getItem("maaref-company-setup-wizard-v1") || "{}").data?.productId, product:document.querySelector('#cwWizardBody [data-cw-field="product"]')?.value}));
  const planOptionDiagnostics = await page.locator('#cwWizardBody [data-cw-field="plan"] option').evaluateAll(options => options.map(o => ({text:o.textContent,disabled:o.disabled})));
  const dashboardCatalogPlans = await page.evaluate((id) => window.maarefOwnerCatalog?.products?.find(p => p.id === id)?.plans || null, catalogProductId);
  const inactivePlanRows = psql("select count(*) from commercial.product_plans where id='" + inactivePlanId + "'::uuid and is_active = false;");
  assert.equal(inactivePlanRows, "1", "The inactive plan fixture must exist in the isolated database.");
  assert.equal(dashboardCatalogPlans?.length, 2, "The owner dashboard RPC must return active and inactive plans for eligibility explanations.");
  assert.ok(selectedProductState.productId === catalogProductId && selectedProductState.product === catalogProductId, "The wizard must persist the selected catalog product ID in its documented local draft and keep the matching option selected. Actual: " + JSON.stringify(selectedProductState));
  assert.equal(planOptionDiagnostics.length, 3, "The plan selector must show the placeholder and both catalog plans.");
  const inactivePlanOption = planOptionDiagnostics.find(o => o.text.includes("Inactive Browser Plan"));
  assert.ok(inactivePlanOption?.disabled && inactivePlanOption.text.includes("الخطة غير نشطة"),
    "Inactive plans must be disabled with an explicit reason. Rendered plan options: " + JSON.stringify(planOptionDiagnostics));
  await fillWizardField("plan", "Browser Trial Plan (0 EGP)");
  await fillWizardField("period", "شهر");
  await fillWizardField("branchesLimit", "2");
  await fillWizardField("usersLimit", "5");
  await fillWizardField("collection", "تحصيل مركزي بواسطة معارف");
  await page.locator("#cwWizardNext").click();
  const reviewText = await page.locator("#cwWizardBody").innerText();
  const persistedWizard = await page.evaluate(() => JSON.parse(localStorage.getItem("maaref-company-setup-wizard-v1") || "{}"));
  assert.equal(persistedWizard.data?.taxId, undefined, "Tax identifiers must not be persisted in browser local storage.");
  for (const expected of [
    "شركة اختبار قانونية", "مسؤول الاختبار", "TEST-TAX-001",
    "public-contact@maaref.test", "https://maps.example.test/location",
    "Browser Reseller Fixture",
    "Browser Catalog Product", "Browser Trial Plan",
    "المنتج والخطة المختاران من الكتالوج",
    "الرقم الضريبي لا يُحفظ في المسودة المحلية",
    "هذا المعالج يحفظ مسودة محلية فقط",
    "اختيارات النشاط والمميزات لا تمنح استحقاقات تلقائيًا",
  ]) assert.ok(reviewText.includes(expected), "Company wizard final review missing: " + expected);
  assert.match(reviewText, /موانع الإنشاء الإنتاجي/);
  assert.equal(await page.locator("#companyWizardModal").getAttribute("class").then(v => v.includes("open")), true);
  console.log("PASS company wizard: all entered details are reviewed and production blockers are explicit; no company creation submitted.");
  // Close the modal before exercising the remaining owner action forms.
  await page.locator("#cwWizardClose").click();
  await page.waitForFunction(() => !document.getElementById("companyWizardModal")?.classList.contains("open"));

  // Verify that activity actions open the correct task-specific form, not a generic form.
  const formCases = [
    { title: "مراجعة حجز ملعب", group: "الحجوزات", fields: ["booking", "venue", "pitch", "startTime", "endTime"] },
    { title: "مراجعة تأخير تجهيز مطعم", group: "المطاعم", fields: ["order", "stage", "promised", "elapsed", "recovery"] },
    { title: "مراجعة ربط طلب الطعام بالتوصيل", group: "المطاعم", fields: ["delivery", "handoffMode", "courierState"] },
    { title: "مراجعة طلب طعام جديد", group: "المطاعم", fields: ["items", "receivedAt", "acceptance", "prepTime"] },
    { title: "مراجعة إعداد بطولة", group: "الرياضة", fields: ["competition", "format", "teams", "venues"] },
    { title: "مراجعة تنفيذ مباراة", group: "الرياضة", fields: ["match", "teams", "score", "officials"] },
    { title: "مراجعة تحديث مخزون", group: "المخزون والتوافر", fields: ["stockBefore", "movement", "stockAfter"] },
    { title: "مراجعة إلغاء أو تعديل حجز", group: "الحجوزات", fields: ["policy", "paid", "refundDue"] },
    { title: "مراجعة تعارض موعد", group: "تقويم الحجوزات", fields: ["bookingA", "bookingB", "resolution"] },
    { title: "مراجعة ملف ملعب", group: "الملاعب والمنشآت", fields: ["facilities", "capacity", "readiness"] },
    { title: "مراجعة أهلية لاعب", group: "الأهلية والانتقالات والمشاركة", fields: ["eligibility", "transfer", "documents"] },
  ];
  for (const testCase of formCases) {
    const action = page.locator('[data-action="' + testCase.title + '"][data-group="' + testCase.group + '"]').first();
    const pageId = await action.evaluate((el) => el.closest(".page")?.id);
    assert.ok(pageId, 'Action is not inside a page: ' + testCase.title);
    await page.evaluate((id) => {
      const pageKey = id.replace(/^page-/, "");
      const target = document.getElementById(id);
      if (!target) throw new Error("Owner page is missing: " + pageKey);

      const navButton = document.querySelector('#nav button[data-page="' + pageKey + '"]');
      if (navButton) {
        navButton.click();
      } else {
        // Nested pages are intentionally reached from their parent page via data-go,
        // not duplicated in the primary navigation.
        const entryButton = document.querySelector('[data-go="' + pageKey + '"]');
        const parentPage = entryButton?.closest(".page");
        const parentKey = parentPage?.id.replace(/^page-/, "");
        const parentNavButton = parentKey
          ? document.querySelector('#nav button[data-page="' + parentKey + '"]')
          : null;
        if (!entryButton || !parentPage || !parentNavButton) {
          throw new Error("No primary or parent navigation path exists for " + pageKey);
        }
        parentNavButton.click();
        if (!parentPage.classList.contains("active")) {
          throw new Error("Owner parent page did not become active: " + parentKey);
        }
        entryButton.click();
      }

      if (!target.classList.contains("active")) {
        throw new Error("Owner page did not become active through its UI path: " + pageKey);
      }
    }, pageId);
    await action.scrollIntoViewIfNeeded();
    await action.click();
    await page.waitForFunction(() => document.getElementById("modal")?.classList.contains("open"));
    for (const field of testCase.fields) {
      assert.equal(await page.locator('#modalFields [data-field="' + field + '"]').count(), 1,
        'Wrong form for "' + testCase.title + '": missing field "' + field + '"');
    }
    if (testCase.title === "مراجعة حجز ملعب") {
      assert.ok(await page.locator("#ownerActionWizardProgress .owner-action-chip").count() >= 2,
        "Owner action forms must use the shared sequential stepper.");
      let wizardGuard = 0;
      while (!(await page.locator("#ownerActionWizardNext").isDisabled()) && wizardGuard++ < 8) {
        await page.locator("#modalFields .field:not(.owner-action-field-hidden) [data-field]").evaluateAll((els) => {
          for (const el of els) {
            if (el.tagName === "SELECT") el.value = [...el.options].find(o => o.value)?.value || "";
            else if (el.type === "number") el.value = "1";
            else if (el.type === "date") el.value = "2026-12-23";
            else if (el.type === "datetime-local") el.value = "2026-12-23T10:00";
            else if (el.type === "time") el.value = "10:00";
            else if (el.type === "email") el.value = "owner-flow@maaref.test";
            else el.value = "قيمة اختبار";
          }
        });
        await page.locator("#ownerActionWizardNext").click();
      }
      assert.ok(wizardGuard < 8, "Owner action wizard did not reach final review.");
      assert.ok(await page.locator("#ownerActionWizardSummary article").count() > 0);
    }
    console.log('PASS task-specific form: ' + testCase.title);
    await page.locator("#close").click();
    await page.locator("#modal").waitFor({ state: "hidden" });
    assert.equal(await page.locator("#modal").evaluate((el) => el.classList.contains("open")), false, "Previous action modal must close before the next action is clicked.");
  }

  // Exercise the guided company onboarding journey and its activity-dependent feature selection.
  await page.locator('#nav button[data-page="companies"]').evaluate((el) => el.click());
  // Use the dedicated company-page action, not a same-label action elsewhere in the dashboard.
  const companyButton = page.locator('#page-companies [data-action="إضافة شركة مباشرة"][data-group="الشركات"]');
  assert.equal(await companyButton.count(), 1, "The companies page must expose exactly one direct-company wizard action.");
  await companyButton.click();
  await page.waitForFunction(() => {
    const body = document.querySelector("#cwWizardBody");
    return document.getElementById("companyWizardModal")?.classList.contains("open")
      && Boolean(body?.textContent?.trim());
  }, null, { timeout: 10000 });
  // The previous test closed the wizard while it was on the final review step.
  // Reopening must resume the saved review, not silently discard the draft or force step zero.
  const resumedDraftText = await page.locator("#cwWizardBody").innerText();
  assert.ok(resumedDraftText.includes("شركة اختبار مراجعة المعالج"),
    "Reopening the company wizard must restore the previously saved draft review.");
  assert.match(resumedDraftText, /موانع الإنشاء الإنتاجي/);
  for (let step = 0; step < 6; step++) await page.locator("#cwWizardBack").click();
  await page.waitForFunction(() => Boolean(document.querySelector('#cwWizardBody [data-cw-field="name"]')));
  const wizardState = await page.evaluate(() => ({
    modalExists: Boolean(document.getElementById("companyWizardModal")),
    modalOpen: document.getElementById("companyWizardModal")?.classList.contains("open") ?? false,
    addButtonExists: Boolean(document.getElementById("cwAdd")),
    buttonDisabled: document.querySelector('[data-action="إضافة شركة مباشرة"][data-group="الشركات"]')?.disabled ?? null,
    pageActive: document.getElementById("page-companies")?.classList.contains("active") ?? false,
  }));
  assert.ok(wizardState.modalOpen, "Company wizard did not open. State=" + JSON.stringify(wizardState) + "; browserErrors=" + browserErrors.join(" | "));
  assert.equal(await page.locator("#cwWizardProgress span").count(), 7, "Company setup must expose seven ordered steps.");
  await page.locator('#cwWizardBody [data-cw-field="name"]').fill("شركة اختبار المعالج " + suffix);
  await page.locator('#cwWizardBody [data-cw-field="manager"]').fill("مسؤول الاختبار");
  const ownerAccountEmail = page.locator('#cwWizardBody [data-cw-field="ownerAccountEmail"]');
  const contactEmail = page.locator('#cwWizardBody [data-cw-field="contactEmail"]');
  assert.equal(await ownerAccountEmail.count(), 1, "Company owner account email must be a distinct required field.");
  assert.equal(await contactEmail.count(), 1, "Company public contact email must be a separate optional field.");
  await ownerAccountEmail.fill("not-an-email");
  await page.locator('#cwWizardBody [data-cw-field="phone"]').fill("01000000000");
  await page.locator("#cwWizardNext").click();
  assert.match(await page.locator("#cwWizardProgress span.active").textContent(), /بيانات الشركة$/,
    "Invalid owner account email must block progression.");
  assert.match(await page.locator("#cwWizardMessage").textContent(), /بريد حساب المالك/);
  await ownerAccountEmail.fill(owner.email);
  await contactEmail.fill("contact@maaref.test");
  await page.locator("#cwWizardNext").click();
  await page.locator('#cwWizardBody [data-cw-field="activity"]').selectOption({ label: "مطاعم وكافيهات" });
  await page.locator('#cwWizardBody [data-cw-field="customerType"]').selectOption({ label: "أفراد وشركات" });
  await page.locator("#cwWizardNext").click();
  await page.locator('#cwWizardBody [data-cw-field="governorate"]').fill("القاهرة");
  await page.locator('#cwWizardBody [data-cw-field="city"]').fill("القاهرة الجديدة");
  await page.locator('#cwWizardBody [data-cw-field="district"]').fill("التجمع");
  await page.locator('#cwWizardBody [data-cw-field="address"]').fill("عنوان اختبار داخل بيئة معزولة");
  await page.locator('#cwWizardBody [data-cw-field="coverage"]').fill("القاهرة الجديدة");
  await page.locator("#cwWizardNext").click();
  await page.locator("#cwWizardNext").click();
  assert.ok(await page.locator('#cwWizardBody [data-cw-module="منيو إلكتروني وأقسام وأصناف"]').isVisible(),
    "Restaurant activity must offer restaurant menu modules.");
  await page.locator('#cwWizardBody [data-cw-module="منيو إلكتروني وأقسام وأصناف"]').check();
  await page.locator("#cwWizardNext").click();
  await page.locator('#cwWizardBody [data-cw-field="collection"]').selectOption({ label: "تحصيل مركزي بواسطة معارف" });
  await page.locator("#cwWizardNext").click();
  assert.match(await page.locator("#cwWizardBody").textContent(), /مطاعم وكافيهات/);
  assert.match(await page.locator("#cwWizardBody").textContent(), /منيو إلكتروني/);
  await page.locator("#cwWizardNext").click();
  assert.equal(await page.locator("#companyWizardModal").isVisible(), false);
  assert.ok(await page.locator("#cwRows").getByText("شركة اختبار المعالج " + suffix).count(),
    "Completed company wizard must add a local company setup draft to the registry.");
  console.log("PASS guided company setup: seven steps, activity-based modules, review and local draft.");

  // Exercise the reusable sequential workflow engine on company, staff and booking administration actions.
  await page.goto("http://127.0.0.1:4173/commercial-admin-preview.html");
  for (const actionIndex of [2, 8, 21, 23, 46, 47, 48]) {
    await page.evaluate((index) => window.openAction(index), actionIndex);
    await page.waitForFunction(() => !document.getElementById("actionModal")?.classList.contains("hidden"));
    assert.ok(await page.locator("#actionStepProgress .action-step-chip").count() >= 2,
      "Every administrative action must expose sequential steps and a final review.");
    let guard = 0;
    while (!(await page.locator("#actionStepNext").isDisabled()) && guard++ < 8) {
      await page.locator("#actionFields .control-field:not(.action-step-hidden) [data-field]").evaluateAll((els) => {
        for (const el of els) {
          if (el.tagName === "SELECT") el.value = [...el.options].find(o => o.value)?.value || "";
          else if (el.type === "number") el.value = "1";
          else if (el.type === "date") el.value = "2026-12-23";
          else if (el.type === "datetime-local") el.value = "2026-12-23T10:00";
          else if (el.type === "time") el.value = "10:00";
          else if (el.type === "email") el.value = "workflow-test@maaref.test";
          else if (el.type === "url") el.value = "https://example.com";
          else el.value = "قيمة اختبار";
          el.dispatchEvent(new Event("input", { bubbles: true }));
          el.dispatchEvent(new Event("change", { bubbles: true }));
        }
      });
      await page.locator("#actionStepNext").click();
    }
    assert.ok(guard < 8, "Sequential action wizard did not reach final review.");
    assert.ok(await page.locator("#actionReviewSummary .action-review-item").count() > 0,
      "Final review must summarize the entered fields.");
    console.log("PASS sequential admin workflow: " + actionIndex);
    await page.evaluate(() => window.closeAction());
    await page.waitForFunction(() => document.getElementById("actionModal")?.classList.contains("hidden"));
  }

  // Verify the shared form stepper used by provider, courier and other onboarding forms.
  await page.goto("http://127.0.0.1:4173/tests/step-flow-fixture.html");
  assert.equal(await page.locator(".maaref-step-chip").count(), 4, "Shared stepper must group identity, location, services and final review.");
  await page.locator(".maaref-step-controls button").last().click();
  assert.match(await page.locator(".maaref-step-status").textContent(), /أكمل الحقول المطلوبة/);
  await page.locator('#providerSetupForm [name="name"]').fill("نشاط اختبار");
  await page.locator('#providerSetupForm [name="account_type"]').selectOption("company");
  await page.locator(".maaref-step-controls button").last().click();
  assert.match(await page.locator(".maaref-step-title").textContent(), /الموقع والتواصل/);
  await page.locator('#providerSetupForm [name="city"]').fill("القاهرة");
  await page.locator(".maaref-step-controls button").last().click();
  assert.match(await page.locator(".maaref-step-title").textContent(), /النشاط والخدمات/);
  await page.locator('#providerSetupForm [name="specialties"]').fill("خدمات اختبار");
  await page.locator(".maaref-step-controls button").last().click();
  assert.match(await page.locator(".maaref-step-title").textContent(), /المراجعة النهائية/);
  assert.ok(await page.locator(".maaref-step-summary article").count() >= 4);
  await page.locator("#submitSetup").click();
  assert.equal(await page.locator("#result").textContent(), "submitted");
  console.log("PASS shared onboarding stepper: required validation, next/back flow, final review and submit.");

  // Return from the step-flow fixture to the actual owner command center before testing its isolated write workbench.
  runtime = { ...runtime, accessToken: owner.token, userId: owner.id };
  await page.goto("http://127.0.0.1:4173/owner-preview");
  await page.waitForSelector("#ownerIsolatedWriteWorkbench");

  // Exercise actual owner write controls on the full command-center page.
  await page.locator("#ownerWriteProductId").fill(productId);
  await page.locator("#ownerWriteLifecycle").selectOption("available");
  await page.locator("#ownerWriteLifecycleButton").click();
  await page.waitForFunction(() => document.getElementById("ownerIsolatedWriteWorkbench")?.dataset.lastMutation !== "pending");
  assert.match(await page.locator("#ownerWriteStatus").textContent(), /تم تحديث حالة المنتج/);
  await page.locator("#ownerWritePlanCode").fill(planCode);
  await page.locator("#ownerWritePlanName").fill("Browser Integration Plan");
  await page.locator("#ownerWritePlanPrice").fill("25");
  await page.locator("#ownerWritePlanPeriod").selectOption("monthly");
  await page.locator("#ownerWritePlanButton").click();
  await page.waitForFunction(() => document.getElementById("ownerIsolatedWriteWorkbench")?.dataset.lastMutation !== "pending");
  const lifecycle = psql("select lifecycle_status from commercial.products where id='" + productId + "'::uuid;");
  const planCount = psql("select count(*) from commercial.product_plans where product_id='" + productId + "'::uuid and code='" + planCode + "';");
  const productAuditCount = psql("select count(*) from commercial.audit_log where entity_id='" + productId + "'::uuid and entity_table='products' and action='products.updated';");
  const planAuditCount = psql("select count(*) from commercial.audit_log where actor_user_id='" + owner.id + "'::uuid and entity_table='product_plans' and action='product_plans.created';");
  assert.equal(lifecycle, "available", "Owner browser lifecycle mutation did not persist.");
  assert.equal(planCount, "1", "Owner browser plan creation did not persist.");
  assert.equal(productAuditCount, "1", "Product lifecycle mutation must create exactly one audit event.");
  assert.equal(planAuditCount, "1", "Product plan creation must create exactly one audit event.");
  console.log("PASS actual owner dashboard browser writes: product lifecycle and product plan creation persisted with audit events.");
  // Company onboarding, status changes and policy changes are exercised through the actual dashboard.
  await page.locator("#ownerWriteTenantName").fill("Browser Tenant " + suffix);
  await page.locator("#ownerWriteTenantEmail").fill(owner.email);
  await page.locator("#ownerWriteTenantContactEmail").fill("public-contact-" + suffix + "@maaref.test");
  await page.locator("#ownerWriteTenantButton").click();
  await page.waitForFunction(() => document.getElementById("ownerIsolatedWriteWorkbench")?.dataset.lastMutation !== "pending");
  const tenantMutation = await page.locator("#ownerIsolatedWriteWorkbench").getAttribute("data-last-mutation");
  const tenantStatus = await page.locator("#ownerWriteStatus").textContent();
  assert.equal(tenantMutation, "success", "Direct tenant onboarding RPC failed in browser: " + tenantStatus);
  console.log("INFO direct tenant onboarding UI: " + tenantStatus);
  const tenantId = psql("select id::text from commercial.business_tenants where display_name = 'Browser Tenant " + suffix + "' and lower(contact_email) = lower('public-contact-" + suffix + "@maaref.test') order by created_at desc limit 1;");
  assert.match(tenantId, /^[0-9a-f-]{36}$/i, "Direct tenant onboarding did not persist.");
  assert.equal(psql("select count(*) from commercial.tenant_memberships where tenant_id = '" + tenantId + "'::uuid and user_id = '" + owner.id + "'::uuid and member_role = 'owner' and membership_status = 'active' and activated_at is not null;"), "1", "Direct tenant onboarding must activate exactly the registered owner membership.");
  assert.equal(psql("select contact_email from commercial.business_tenants where id = '" + tenantId + "'::uuid;"), "public-contact-" + suffix + "@maaref.test", "Public contact email must not be replaced with the owner's account email.");
  console.log("PASS isolated owner browser company creation keeps owner account email and public contact email separate.");
  await page.locator("#ownerWriteTenantId").fill(tenantId);
  await page.locator("#ownerWriteTenantStatus").selectOption("active");
  await page.locator("#ownerWriteTenantStatusButton").click();
  await page.waitForFunction(() => document.getElementById("ownerIsolatedWriteWorkbench")?.dataset.lastMutation !== "pending");
  assert.equal(psql("select status from commercial.business_tenants where id = '" + tenantId + "'::uuid;"), "active", "Tenant status update did not persist.");
  assert.ok(Number(psql("select count(*) from commercial.audit_log where entity_id = '" + tenantId + "'::uuid and entity_table = 'business_tenants';")) >= 2, "Tenant creation/status changes must be audited.");
  await page.locator("#ownerWritePolicyScope").selectOption("tenant");
  await page.locator("#ownerWritePolicyCapability").fill("tenant.view_dashboard");
  await page.locator("#ownerWritePolicyAllowed").selectOption("true");
  await page.locator("#ownerWritePolicyButton").click();
  await page.waitForFunction(() => document.getElementById("ownerIsolatedWriteWorkbench")?.dataset.lastMutation !== "pending");
  assert.equal(psql("select is_allowed::text from commercial.owner_access_policies where scope_type = 'tenant' and scope_id = '" + tenantId + "'::uuid and capability_key = 'tenant.view_dashboard';"), "true", "Owner policy write did not persist.");
  assert.equal(psql("select count(*) from commercial.audit_log where entity_id = '" + tenantId + "'::uuid and entity_table = 'owner_access_policies' and action = 'owner_access_policy_changed';"), "1", "Policy write must create exactly one audit event.");
  for (const capability of ["tenant.manage_restaurants","tenant.manage_delivery"]) {
    await page.locator("#ownerWritePolicyCapability").fill(capability);
    await page.locator("#ownerWritePolicyButton").click();
    await page.waitForFunction(() => document.getElementById("ownerIsolatedWriteWorkbench")?.dataset.lastMutation !== "pending");
    assert.equal(await page.locator("#ownerIsolatedWriteWorkbench").getAttribute("data-last-mutation"), "success", "Approved tenant capability was rejected by owner UI: " + capability);
    assert.equal(psql("select is_allowed::text from commercial.owner_access_policies where scope_type = 'tenant' and scope_id = '" + tenantId + "'::uuid and capability_key = '" + capability + "';"), "true", "Approved tenant capability was not persisted: " + capability);
  }
  console.log("PASS owner browser direct tenant onboarding, tenant activation and access policy write with audit events.");

  runtime = { ...runtime, accessToken: nonOwner.token, userId: nonOwner.id };
  await page.reload();
  await page.locator("#ownerLiveLoad-dashboard").click();
  await page.waitForFunction(() => document.getElementById("ownerLiveResult-dashboard")?.dataset.loaded === "false");
  assert.match(await page.locator("#ownerLiveStatus").textContent(), /OWNER_FORBIDDEN/);
  await page.locator("#ownerWriteProductId").fill(productId);
  await page.locator("#ownerWriteLifecycle").selectOption("retired");
  await page.locator("#ownerWriteLifecycleButton").click();
  await page.waitForFunction(() => document.getElementById("ownerIsolatedWriteWorkbench")?.dataset.lastMutation !== "pending");
  assert.equal(await page.locator("#ownerIsolatedWriteWorkbench").getAttribute("data-last-error-code"), "42501");
  assert.equal(psql("select lifecycle_status from commercial.products where id='" + productId + "'::uuid;"), "available", "Rejected non-owner write changed product state.");
  assert.equal(psql("select count(*) from commercial.product_plans where product_id='" + productId + "'::uuid and code='" + planCode + "';"), "1", "Rejected non-owner write changed plan records.");
  await page.locator("#ownerWriteTenantId").fill(tenantId);
  await page.locator("#ownerWriteTenantStatus").selectOption("suspended");
  await page.locator("#ownerWriteTenantStatusButton").click();
  await page.waitForFunction(() => document.getElementById("ownerIsolatedWriteWorkbench")?.dataset.lastMutation !== "pending");
  assert.equal(await page.locator("#ownerIsolatedWriteWorkbench").getAttribute("data-last-error-code"), "42501");
  assert.equal(psql("select status from commercial.business_tenants where id = '" + tenantId + "'::uuid;"), "active", "Rejected non-owner tenant write changed company state.");
  await page.locator("#ownerWritePolicyScope").selectOption("tenant");
  await page.locator("#ownerWritePolicyCapability").fill("tenant.view_dashboard");
  await page.locator("#ownerWritePolicyAllowed").selectOption("false");
  await page.locator("#ownerWritePolicyButton").click();
  await page.waitForFunction(() => document.getElementById("ownerIsolatedWriteWorkbench")?.dataset.lastMutation !== "pending");
  assert.equal(await page.locator("#ownerIsolatedWriteWorkbench").getAttribute("data-last-error-code"), "42501");
  assert.equal(psql("select is_allowed::text from commercial.owner_access_policies where scope_type = 'tenant' and scope_id = '" + tenantId + "'::uuid and capability_key = 'tenant.view_dashboard';"), "true", "Rejected non-owner policy write changed access policy.");
  console.log("PASS browser non-owner denied by live local PostgREST read and write RPCs (42501), with no persisted changes.");
  console.log("PASS real Chromium-to-local-Supabase owner read integration.");
  console.log("PASS actual commercial owner command-center page reads all five panels and executes owner-only writes in isolated mode.");
} finally {
  if (browser) await browser.close();
  if (server) await new Promise((done) => server.close(done));
  if (owner?.id) {
    try { psql(`delete from public.platform_admins where user_id = '${owner.id}'::uuid;`); }
    catch (e) { process.stderr.write(`WARN owner row cleanup: ${e.message}\n`); }
  }
  await Promise.all([deleteUser(owner?.id), deleteUser(nonOwner?.id)]);
}
