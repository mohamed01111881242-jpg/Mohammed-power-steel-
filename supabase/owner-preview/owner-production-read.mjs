if (window.MAAREF_OWNER_TEST_RUNTIME?.isIsolatedTestRuntime === true) {
  document.getElementById("ownerProductionLogin")?.setAttribute("hidden", "");
  document.getElementById("ownerAppShell")?.removeAttribute("hidden");
} else {
let createClient;
try {
  ({ createClient } = await import("https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.120.1/+esm"));
} catch {
  const loginMessage = document.getElementById("ownerProductionLoginMessage");
  if (loginMessage) loginMessage.textContent = "تعذر تحميل مكتبة الاتصال الآمن. أعد تحميل الصفحة أو جرّب اتصالًا آخر.";
}
if (createClient) {

const SUPABASE_URL = "https://llkxjglbxxsrhagjfhqx.supabase.co";
const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY";
const RPC = Object.freeze({
  dashboard: "commercial_owner_dashboard",
  directory: "commercial_owner_admin_directory",
  accessTargets: "commercial_owner_access_targets",
  finance: "commercial_owner_financial_dashboard",
  support: "commercial_owner_support_dashboard",
});

const byId = (id) => document.getElementById(id);
const shell = byId("ownerAppShell");
const gate = byId("ownerProductionLogin");
const form = byId("ownerProductionLoginForm");
const message = byId("ownerProductionLoginMessage");
const logout = byId("ownerProductionLogout");
const statusNode = byId("ownerLiveStatus");
const supabase = createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: false },
});

let connected = false;

function setStatus(text, state = "neutral") {
  if (!statusNode) return;
  statusNode.textContent = text;
  statusNode.dataset.state = state;
}
function showLogin(text = "سجّل الدخول بحساب مالك المنصة.") {
  connected = false;
  if (shell) shell.hidden = true;
  if (gate) gate.hidden = false;
  if (message) message.textContent = text;
}
function validate(kind, data) {
  const contracts = {
    dashboard: ["resellers", "products"],
    directory: ["direct_companies", "reseller_companies", "resellers", "products"],
    accessTargets: ["resellers", "tenants", "policies"],
    finance: ["invoices", "collection_reports", "settlements", "ledger"],
    support: ["staff", "cases"],
  };
  if (!data || typeof data !== "object" || contracts[kind].some((key) => !Array.isArray(data[key]))) {
    throw new Error("استجابة قاعدة البيانات غير مطابقة للعقد المتوقع.");
  }
  if (kind === "support" && !data.metrics) throw new Error("بيانات مؤشرات الدعم غير مكتملة.");
  return data;
}
async function verifyOwner() {
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData?.user?.id) throw new Error("تعذر التحقق من جلسة الدخول.");
  const { data, error } = await supabase.rpc(RPC.dashboard);
  if (error) throw new Error(error.code === "42501"
    ? "الحساب مسجل، لكنه لا يملك صلاحية مسؤول المنصة."
    : "تعذر التحقق من صلاحية المالك عبر قاعدة البيانات.");
  return { user: userData.user, dashboard: validate("dashboard", data) };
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
function renderHomeDashboard(data) {
  const r = byId("ownerHomeResellers");
  const p = byId("ownerHomeProducts");
  if (r) r.textContent = String(data.resellers.length);
  if (p) p.textContent = String(data.products.length);
  const rs = byId("ownerHomeResellersSource");
  const ps = byId("ownerHomeProductsSource");
  if (rs) rs.textContent = "من قاعدة الإنتاج · قراءة فقط";
  if (ps) ps.textContent = "من قاعدة الإنتاج · قراءة فقط";
  renderCounts(byId("ownerLiveResult-dashboard"), [["الموزعون", data.resellers.length], ["المنتجات", data.products.length]]);
}
function renderPanel(kind, data) {
  const output = byId("ownerLiveResult-" + kind);
  if (kind === "dashboard") {
    renderHomeDashboard(data);
    return [["الموزعون", data.resellers.length], ["المنتجات", data.products.length]];
  }
  if (kind === "directory") {
    const direct = data.direct_companies.length;
    const resellerCompanies = data.reseller_companies.length;
    const directNode = byId("ownerHomeDirectCompanies");
    const resellerNode = byId("ownerHomeResellerCompanies");
    if (directNode) directNode.textContent = String(direct);
    if (resellerNode) resellerNode.textContent = String(resellerCompanies);
    const ds = byId("ownerHomeDirectCompaniesSource");
    const rs = byId("ownerHomeResellerCompaniesSource");
    if (ds) ds.textContent = "من قاعدة الإنتاج · قراءة فقط";
    if (rs) rs.textContent = "من قاعدة الإنتاج · قراءة فقط";
    return [["الشركات المباشرة", direct], ["شركات الموزعين", resellerCompanies],
      ["الموزعون", data.resellers.length], ["المنتجات", data.products.length]];
  }
  if (kind === "accessTargets") return [
    ["الموزعون", data.resellers.length], ["الشركات", data.tenants.length], ["السياسات", data.policies.length],
  ];
  if (kind === "finance") return [
    ["الفواتير", data.invoices.length], ["تقارير التحصيل", data.collection_reports.length],
    ["التسويات", data.settlements.length], ["حركات الدفتر", data.ledger.length],
  ];
  return [
    ["فريق الدعم", data.staff.length], ["التذاكر", data.cases.length],
    ["مفتوحة", Number(data.metrics.open_cases || 0)],
    ["حرجة", Number(data.metrics.critical_cases || 0)],
    ["متأخرة", Number(data.metrics.overdue_cases || 0)],
  ];
}
async function loadPanel(kind, button) {
  if (!connected || !RPC[kind]) return;
  const output = byId("ownerLiveResult-" + kind);
  button.disabled = true;
  output.textContent = "جارٍ القراءة من قاعدة الإنتاج...";
  setStatus("جارٍ تحميل بيانات " + kind + " من قاعدة الإنتاج — قراءة فقط.", "loading");
  try {
    const { data, error } = await supabase.rpc(RPC[kind]);
    if (error) {
      if (error.code === "42501" || error.code === "401") {
        await supabase.auth.signOut();
        showLogin("انتهت صلاحية الجلسة أو لم تعد الصلاحية متاحة. سجّل الدخول مجددًا.");
      }
      throw error;
    }
    const safeData = validate(kind, data);
    renderCounts(output, renderPanel(kind, safeData));
    output.dataset.loaded = "true";
    setStatus("تم تحميل " + kind + " من قاعدة الإنتاج بنجاح. قراءة فقط.", "success");
  } catch (error) {
    output.textContent = error?.message || "تعذر تحميل البيانات.";
    output.dataset.loaded = "false";
    setStatus(error?.message || "فشل تحميل البيانات من قاعدة الإنتاج.", "error");
  } finally {
    button.disabled = false;
  }
}
function connectReadOnlyUi(dashboardData) {
  if (connected) return;
  connected = true;
  renderHomeDashboard(dashboardData);
  for (const kind of Object.keys(RPC)) {
    const button = byId("ownerLiveLoad-" + kind);
    if (!button) continue;
    button.disabled = false;
    button.addEventListener("click", () => loadPanel(kind, button));
  }
  const badge = document.querySelector(".top .pill");
  if (badge) badge.textContent = "متصل بقاعدة الإنتاج · قراءة فقط";
  const heading = byId("ownerLiveHeading");
  if (heading) heading.textContent = "بيانات المالك من قاعدة الإنتاج";
  setStatus("تم التحقق من حساب المالك. الاتصال بالإنتاج جاهز للقراءة فقط؛ لا توجد عمليات كتابة.", "success");
}
async function unlockAfterVerification() {
  const { user, dashboard } = await verifyOwner();
  if (gate) gate.hidden = true;
  if (shell) shell.hidden = false;
  const userLabel = byId("ownerProductionUser");
  if (userLabel) userLabel.textContent = user.email || "حساب المالك";
  connectReadOnlyUi(dashboard);
}
form?.addEventListener("submit", async (event) => {
  event.preventDefault();
  const email = byId("ownerProductionEmail")?.value.trim();
  const password = byId("ownerProductionPassword")?.value;
  const submit = byId("ownerProductionLoginSubmit");
  if (!email || !password) {
    if (message) message.textContent = "اكتب البريد الإلكتروني وكلمة المرور.";
    return;
  }
  submit.disabled = true;
  if (message) message.textContent = "جارٍ تسجيل الدخول والتحقق من صلاحية المالك...";
  try {
    const { error } = await supabase.auth.signInWithPassword({ email, password });
    if (error) throw new Error("تعذر تسجيل الدخول. راجع البريد وكلمة المرور.");
    await unlockAfterVerification();
    form.reset();
  } catch (error) {
    await supabase.auth.signOut();
    showLogin(error?.message || "فشل التحقق من حساب المالك.");
  } finally {
    submit.disabled = false;
  }
});
logout?.addEventListener("click", async () => {
  await supabase.auth.signOut();
  showLogin("تم تسجيل الخروج.");
});
supabase.auth.onAuthStateChange((event) => {
  if (event === "SIGNED_OUT") showLogin("تم تسجيل الخروج. سجّل الدخول للمتابعة.");
});

showLogin();
supabase.auth.getSession().then(async ({ data, error }) => {
  if (error || !data?.session) return;
  try {
    await unlockAfterVerification();
  } catch {
    await supabase.auth.signOut();
    showLogin("الجلسة الحالية ليست جلسة مالك مخوّل. سجّل الدخول بحساب المالك.");
  }
});
}
}
