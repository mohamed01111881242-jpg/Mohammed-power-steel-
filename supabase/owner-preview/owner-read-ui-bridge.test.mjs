import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";

class FakeElement {
  constructor() { this.dataset = {}; this.children = []; this.handlers = {}; this.disabled = true; this.textContent = ""; }
  addEventListener(name, fn) { this.handlers[name] = fn; }
  replaceChildren() { this.children = []; }
  append(...nodes) { this.children.push(...nodes); }
}

function installDom() {
  const nodes = new Map();
  for (const key of ["dashboard", "directory", "accessTargets", "finance", "support"]) {
    nodes.set(`ownerLiveLoad-${key}`, new FakeElement());
    nodes.set(`ownerLiveResult-${key}`, new FakeElement());
  }
  nodes.set("ownerLiveStatus", new FakeElement());
  for (const id of ["ownerHomeDirectCompanies", "ownerHomeResellerCompanies", "ownerHomeDirectCompaniesSource", "ownerHomeResellerCompaniesSource", "ownerHomeResellers", "ownerHomeProducts", "ownerHomeResellersSource", "ownerHomeProductsSource", "ownerCompaniesReadOnlyDirectory", "ownerProductsReadOnlyCatalog", "ownerFinanceReadOnlySummary", "ownerSupportReadOnlyCases"]) nodes.set(id, new FakeElement());
  globalThis.document = { getElementById: (id) => nodes.get(id) || null, createElement: () => new FakeElement() };
  globalThis.window = {};
  return nodes;
}

const fixtures = {
  commercial_owner_dashboard: { resellers: [{ id: "r1" }], products: [{ id: "p1" }, { id: "p2" }] },
  commercial_owner_admin_directory: { direct_companies: [{ tenant_id: "d1", display_name: "شركة اختبار مباشرة", status: "active", licenses: [] }], reseller_companies: [{ tenant_id: "rco1", display_name: "شركة اختبار موزع", status: "trialing", reseller_name: "موزع الاختبار", licenses: [{ license_id: "l1" }] }], resellers: [{ id: "r1" }], products: [{ product_id: "p1", code: "MAA-1", name: "نظام اختبار", lifecycle_status: "available", active_licenses: 2, all_licenses: 3 }] },
  commercial_owner_access_targets: { resellers: [], tenants: [{ id: "t1" }], policies: [{ id: "a" }, { id: "b" }] },
  commercial_owner_financial_dashboard: { invoices: [{ id: "i1", status: "issued" }, { id: "i2", status: "paid" }, { id: "i3", status: "issued" }], collection_reports: [{ id: "cr1" }], settlements: [{ id: "s1" }], ledger: [{ id: "l1" }, { id: "l2" }] },
  commercial_owner_support_dashboard: { staff: [], cases: [{ case_id: "c1", company_name: "شركة اختبار الدعم", subject: "مشكلة تسجيل الدخول", priority: "high", status: "open", sla_due_at: "2026-12-22T10:00:00Z" }], metrics: { open_cases: 1, critical_cases: 0, overdue_cases: 0 } },
};

function makeSyntheticOwnerClient(calls) {
  return {
    auth: { getSession: async () => ({ data: { session: { user: { id: "synthetic-owner" } } }, error: null }) },
    rpc: async (name) => { calls.push(name); return { data: fixtures[name], error: null }; },
  };
}

test("owner UI bridge invokes only the five read RPCs and renders counts", async () => {
  const nodes = installDom();
  const { connectOwnerReadUi } = await import("./owner-read-ui-bridge.mjs?test=1");
  const calls = [];
  const supabase = makeSyntheticOwnerClient(calls);
  const result = connectOwnerReadUi({ supabase, supabaseUrl: "http://127.0.0.1:54321" });
  assert.equal(result.panels.length, 5);
  assert.equal(nodes.get("ownerLiveLoad-dashboard").disabled, false);
  await nodes.get("ownerLiveLoad-dashboard").handlers.click();
  const output = nodes.get("ownerLiveResult-dashboard");
  assert.equal(output.dataset.loaded, "true");
  assert.equal(output.children.length, 2);
  assert.equal(output.children[0].children[0].textContent, "الموزعون");
  assert.equal(output.children[0].children[1].textContent, "1");
  assert.deepEqual(calls, ["commercial_owner_dashboard"]);
  assert.equal(nodes.get("ownerLiveStatus").dataset.state, "success");
  assert.equal(nodes.get("ownerHomeResellers").textContent, "1");
  assert.equal(nodes.get("ownerHomeProducts").textContent, "2");
  assert.match(nodes.get("ownerHomeResellersSource").textContent, /قاعدة الاختبار/);
  await nodes.get("ownerLiveLoad-directory").handlers.click();
  assert.equal(nodes.get("ownerHomeDirectCompanies").textContent, "1");
  assert.equal(nodes.get("ownerHomeResellerCompanies").textContent, "1");
  assert.match(nodes.get("ownerHomeDirectCompaniesSource").textContent, /قاعدة الاختبار/);
  const companyRows = nodes.get("ownerCompaniesReadOnlyDirectory").children;
  assert.equal(companyRows.length, 2);
  assert.match(companyRows[0].children[0].textContent, /شركة اختبار مباشرة/);
  assert.match(companyRows[1].children[0].textContent, /شركة اختبار موزع/);
  assert.match(companyRows[1].children[1].textContent, /موزع الاختبار/);
  const catalogRows = nodes.get("ownerProductsReadOnlyCatalog").children;
  assert.equal(catalogRows.length, 1);
  assert.match(catalogRows[0].children[0].textContent, /نظام اختبار/);
  assert.match(catalogRows[0].children[1].textContent, /التراخيص النشطة: 2/);
  await nodes.get("ownerLiveLoad-finance").handlers.click();
  const financeRows = nodes.get("ownerFinanceReadOnlySummary").children;
  assert.equal(financeRows.length, 6);
  assert.match(financeRows[0].children[0].textContent, /الفواتير/);
  assert.equal(financeRows[0].children[1].textContent, "3");
  assert.match(financeRows[4].children[0].textContent, /حالة الفواتير: issued/);
  assert.equal(financeRows[4].children[1].textContent, "2");
  await nodes.get("ownerLiveLoad-support").handlers.click();
  const supportRows = nodes.get("ownerSupportReadOnlyCases").children;
  assert.equal(supportRows.length, 1);
  assert.match(supportRows[0].children[0].textContent, /مشكلة تسجيل الدخول/);
  assert.match(supportRows[0].children[1].textContent, /شركة اختبار الدعم/);
  assert.match(supportRows[0].children[1].textContent, /الأولوية: high/);
});

test("module auto-connects from an in-memory isolated runtime and loads all five panels", async () => {
  const nodes = installDom();
  const calls = [];
  globalThis.window.MAAREF_OWNER_TEST_RUNTIME = {
    supabase: makeSyntheticOwnerClient(calls),
    supabaseUrl: "http://localhost:54321",
  };
  await import("./owner-read-ui-bridge.mjs?auto-boot-test=1");
  for (const key of ["dashboard", "directory", "accessTargets", "finance", "support"]) {
    const button = nodes.get(`ownerLiveLoad-${key}`);
    assert.equal(button.disabled, false, `${key} should be enabled after isolated runtime injection`);
    await button.handlers.click();
    assert.equal(nodes.get(`ownerLiveResult-${key}`).dataset.loaded, "true");
  }
  assert.deepEqual(calls, Object.values({
    dashboard: "commercial_owner_dashboard",
    directory: "commercial_owner_admin_directory",
    accessTargets: "commercial_owner_access_targets",
    finance: "commercial_owner_financial_dashboard",
    support: "commercial_owner_support_dashboard",
  }));
  assert.equal(nodes.get("ownerLiveStatus").dataset.state, "success");
});

test("module stays offline and leaves controls disabled without runtime injection", async () => {
  const nodes = installDom();
  await import("./owner-read-ui-bridge.mjs?offline-boot-test=1");
  assert.equal(nodes.get("ownerLiveLoad-dashboard").disabled, true);
  assert.equal(nodes.get("ownerLiveStatus").dataset.state, "offline");
});

test("owner UI bridge refuses a production endpoint before any RPC", async () => {
  const nodes = installDom();
  const { connectOwnerReadUi } = await import("./owner-read-ui-bridge.mjs?test=2");
  const supabase = makeSyntheticOwnerClient([]);
  assert.throws(() => connectOwnerReadUi({ supabase, supabaseUrl: "https://llkxjglbxxsrhagjfhqx.supabase.co" }), /isolated|local/i);
  assert.equal(nodes.get("ownerLiveLoad-dashboard").disabled, true);
});

test("published owner preview references modules included by the Pages packaging workflow", async () => {
  const root = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
  const html = await readFile(resolve(root, "commercial-owner-command-center-preview.html"), "utf8");
  const workflow = await readFile(resolve(root, ".github/workflows/deploy-commercial-support-preview.yml"), "utf8");
  assert.match(html, /id="ownerProductionLoginForm"/);
  assert.match(html, /const RPC = Object\.freeze\(/);
  assert.match(html, /signInWithPassword\(/);
  assert.doesNotMatch(html, /src="\.\/supabase\/owner-preview\/owner-production-read\.mjs"/);
  assert.match(workflow, /cp commercial-source\/supabase\/owner-preview\/owner-read-adapter\.mjs _site\/preview-commercial\/supabase\/owner-preview\//);
  assert.match(workflow, /cp commercial-source\/supabase\/owner-preview\/owner-read-ui-bridge\.mjs _site\/preview-commercial\/supabase\/owner-preview\//);
});
