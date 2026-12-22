import { createOwnerReadAdapter } from "./owner-read-adapter.mjs";

const PANELS = Object.freeze({
  dashboard: {
    label: "ملخص المالك",
    rpc: "commercial_owner_dashboard",
    counts: (d) => [
      ["الموزعون", d.resellers.length],
      ["المنتجات", d.products.length],
    ],
  },
  directory: {
    label: "الشركات والموزعون",
    rpc: "commercial_owner_admin_directory",
    counts: (d) => [
      ["الشركات المباشرة", d.direct_companies.length],
      ["شركات الموزعين", d.reseller_companies.length],
      ["الموزعون", d.resellers.length],
      ["المنتجات", d.products.length],
    ],
  },
  accessTargets: {
    label: "أهداف الصلاحيات",
    rpc: "commercial_owner_access_targets",
    counts: (d) => [
      ["الموزعون", d.resellers.length],
      ["الشركات", d.tenants.length],
      ["السياسات", d.policies.length],
    ],
  },
  finance: {
    label: "المالية والتحصيل",
    rpc: "commercial_owner_financial_dashboard",
    counts: (d) => [
      ["الفواتير", d.invoices.length],
      ["تقارير التحصيل", d.collection_reports.length],
      ["التسويات", d.settlements.length],
      ["حركات الدفتر", d.ledger.length],
    ],
  },
  support: {
    label: "الدعم والتذاكر",
    rpc: "commercial_owner_support_dashboard",
    counts: (d) => [
      ["فريق الدعم", d.staff.length],
      ["التذاكر", d.cases.length],
      ["مفتوحة", d.metrics.open_cases],
      ["حرجة", d.metrics.critical_cases],
      ["متأخرة", d.metrics.overdue_cases],
    ],
  },
});

const byId = (id) => document.getElementById(id);
const setStatus = (message, state = "neutral") => {
  const node = byId("ownerLiveStatus");
  if (!node) return;
  node.textContent = message;
  node.dataset.state = state;
};

function renderDashboardSummary(data) {
  const resellers = byId("ownerHomeResellers");
  const products = byId("ownerHomeProducts");
  const resellersState = byId("ownerHomeResellersSource");
  const productsState = byId("ownerHomeProductsSource");
  if (resellers) resellers.textContent = String(data.resellers.length);
  if (products) products.textContent = String(data.products.length);
  if (resellersState) resellersState.textContent = "من قاعدة الاختبار · قراءة فقط";
  if (productsState) productsState.textContent = "من قاعدة الاختبار · قراءة فقط";
}

function renderHomeSummary(data) {
  const direct = byId("ownerHomeDirectCompanies");
  const reseller = byId("ownerHomeResellerCompanies");
  const directState = byId("ownerHomeDirectCompaniesSource");
  const resellerState = byId("ownerHomeResellerCompaniesSource");
  if (direct) direct.textContent = String(data.direct_companies.length);
  if (reseller) reseller.textContent = String(data.reseller_companies.length);
  if (directState) directState.textContent = "من قاعدة الاختبار · قراءة فقط";
  if (resellerState) resellerState.textContent = "من قاعدة الاختبار · قراءة فقط";
}

function renderSupportCases(data) {
  const target = byId("ownerSupportReadOnlyCases");
  if (!target) return;
  target.replaceChildren();
  if (!data.cases.length) {
    target.textContent = "لا توجد تذاكر في قاعدة الاختبار.";
    return;
  }
  for (const supportCase of data.cases) {
    const item = document.createElement("div");
    item.className = "owner-live-count";
    const title = document.createElement("span");
    title.textContent = supportCase.subject || "تذكرة بلا عنوان";
    const meta = document.createElement("small");
    meta.textContent = `${supportCase.company_name || supportCase.target_type || "جهة غير محددة"} · الأولوية: ${supportCase.priority || "غير محددة"} · الحالة: ${supportCase.status || "غير محددة"} · SLA: ${supportCase.sla_due_at || "غير محدد"}`;
    item.append(title, meta);
    target.append(item);
  }
}

function renderFinanceSummary(data) {
  const target = byId("ownerFinanceReadOnlySummary");
  if (!target) return;
  target.replaceChildren();
  const rows = [
    ["الفواتير", data.invoices.length],
    ["تقارير التحصيل", data.collection_reports.length],
    ["التسويات", data.settlements.length],
    ["حركات دفتر الأستاذ", data.ledger.length],
  ];
  for (const [label, count] of rows) {
    const item = document.createElement("div");
    item.className = "owner-live-count";
    const name = document.createElement("span");
    name.textContent = label;
    const value = document.createElement("strong");
    value.textContent = String(count);
    item.append(name, value);
    target.append(item);
  }
  const statuses = new Map();
  for (const invoice of data.invoices) {
    const status = invoice.status || "غير محدد";
    statuses.set(status, (statuses.get(status) || 0) + 1);
  }
  for (const [status, count] of statuses) {
    const item = document.createElement("div");
    item.className = "owner-live-count";
    const name = document.createElement("span");
    name.textContent = `حالة الفواتير: ${status}`;
    const value = document.createElement("strong");
    value.textContent = String(count);
    item.append(name, value);
    target.append(item);
  }
}

function renderProductsCatalog(data) {
  const target = byId("ownerProductsReadOnlyCatalog");
  if (!target) return;
  target.replaceChildren();
  if (!data.products.length) {
    target.textContent = "لا توجد منتجات في كتالوج قاعدة الاختبار.";
    return;
  }
  for (const product of data.products) {
    const item = document.createElement("div");
    item.className = "owner-live-count";
    const label = document.createElement("span");
    label.textContent = product.name || product.code || "منتج بلا اسم";
    const meta = document.createElement("small");
    meta.textContent = `${product.code || "بلا رمز"} · الحالة: ${product.lifecycle_status || "غير محدد"} · التراخيص النشطة: ${product.active_licenses ?? 0} · إجمالي التراخيص: ${product.all_licenses ?? 0}`;
    item.append(label, meta);
    target.append(item);
  }
}

function renderCompaniesDirectory(data) {
  const target = byId("ownerCompaniesReadOnlyDirectory");
  if (!target) return;
  target.replaceChildren();
  const rows = [
    ...data.direct_companies.map((company) => ({ ...company, source: "شركة مباشرة", reseller: "—" })),
    ...data.reseller_companies.map((company) => ({ ...company, source: "شركة عبر موزع", reseller: company.reseller_name || "—" })),
  ];
  if (!rows.length) {
    target.textContent = "لا توجد شركات مسجلة في قاعدة الاختبار.";
    return;
  }
  for (const company of rows) {
    const item = document.createElement("div");
    item.className = "owner-live-count";
    const label = document.createElement("span");
    label.textContent = company.display_name || "شركة بلا اسم";
    const meta = document.createElement("small");
    meta.textContent = `${company.source} · الحالة: ${company.status || "غير محدد"} · الموزع: ${company.reseller} · التراخيص: ${company.licenses?.length || 0}`;
    item.append(label, meta);
    target.append(item);
  }
}

function renderCounts(target, rows) {
  target.replaceChildren();
  for (const [label, count] of rows) {
    const item = document.createElement("div");
    item.className = "owner-live-count";
    const name = document.createElement("span");
    name.textContent = label;
    const value = document.createElement("strong");
    value.textContent = String(count);
    item.append(name, value);
    target.append(item);
  }
}

export function connectOwnerReadUi({ supabase, supabaseUrl }) {
  const adapter = createOwnerReadAdapter({ supabase, supabaseUrl });
  for (const [key, panel] of Object.entries(PANELS)) {
    const button = byId(`ownerLiveLoad-${key}`);
    const output = byId(`ownerLiveResult-${key}`);
    if (!button || !output) continue;
    button.disabled = false;
    button.addEventListener("click", async () => {
      button.disabled = true;
      output.textContent = "جارٍ تحميل بيانات الاختبار...";
      setStatus(`جارٍ قراءة ${panel.rpc} من بيئة الاختبار...`, "loading");
      try {
        const data = await adapter[key]();
        if (key === "dashboard") window.maarefOwnerCatalog = { resellers: data.resellers, products: data.products, loadedAt: new Date().toISOString() };
        renderCounts(output, panel.counts(data));
        if (key === "directory") { renderHomeSummary(data); renderCompaniesDirectory(data); renderProductsCatalog(data); }
        if (key === "dashboard") renderDashboardSummary(data);
        if (key === "finance") renderFinanceSummary(data);
        if (key === "support") renderSupportCases(data);
        output.dataset.loaded = "true";
        setStatus(`تمت قراءة ${panel.label} بنجاح من بيئة الاختبار. قراءة فقط.`, "success");
      } catch (error) {
        output.textContent = error?.message || "تعذر تحميل بيانات الاختبار.";
        output.dataset.loaded = "false";
        setStatus(`فشل تحميل ${panel.label}: ${error?.code || "READ_ERROR"}`, "error");
      } finally {
        button.disabled = false;
      }
    });
  }
  setStatus("اتصال القراءة جاهز — لم تُطلب بيانات حتى تضغط زر القسم.", "ready");
  return Object.freeze({ panels: Object.keys(PANELS) });
}

if (typeof window !== "undefined") {
  // Expose only the safe read-only connector; the caller must supply an isolated client.
  window.maarefConnectOwnerReadUi = connectOwnerReadUi;
  const runtime = window.MAAREF_OWNER_TEST_RUNTIME;
  if (runtime?.supabase && runtime?.supabaseUrl) {
    try {
      connectOwnerReadUi(runtime);
    } catch (error) {
      setStatus(`تعذر تهيئة اتصال الاختبار: ${error?.code || "INIT_ERROR"}`, "error");
    }
  } else {
    setStatus("غير متصل: يلزم إعداد عميل Supabase محلي/اختباري وجلسة مالك اختبار.", "offline");
  }
}

