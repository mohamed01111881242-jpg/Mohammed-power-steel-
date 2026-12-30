import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import vm from "node:vm";

const portals = [
  {
    file: "customer.html",
    required: ["requestForm", "customerRequestList", "requestStatus"],
    patterns: [
      [/renderCustomerAuthState\s*\(/, "customer auth state handler"],
      [/signInWithPassword\s*\(/, "password-based customer sign-in"],
      [/list_customer_food_order_delivery_progress/, "customer delivery progress integration"],
    ],
  },
  {
    file: "courier.html",
    required: ["workspace", "refreshTasks", "courierProofForm", "proofPhoto", "submitCourierProof"],
    patterns: [
      [/setCourierAuthenticated\s*\(/, "courier authentication gate"],
      [/submit_delivery_handoff_proof/, "server-validated handoff proof"],
      [/proofResult\.status!=='delivered'/, "structured OTP lockout response handling"],
      [/update_platform_delivery_status/, "platform delivery status RPC"],
      [/async function platformCourierHeartbeat\s*\([\s\S]*?is_platform_courier_scheduled_now[\s\S]*?list_my_platform_courier_leave_requests[\s\S]*?stopNativeCourierTracking\s*\(/, "platform courier shift/leave heartbeat and native tracking stop"],
      [/async function courierHeartbeat\s*\([\s\S]*?stopNativeCourierTracking\s*\(/, "company courier shift-end native tracking stop"],
      [/function stopNativeCourierTracking\s*\([\s\S]*?stopTracking/, "native tracking stop wrapper"],
      [/التتبع الخلفي الأصلي غير متاح في نسخة التطبيق الحالية/, "honest web-only background tracking notice"],
    ],
  },
  {
    file: "admin.html",
    required: ["cloudAuthCard", "adminCourierMetrics", "adminCourierLiveMap", "platformStaffList"],
    patterns: [
      [/<section\b[^>]*\bclass=["'][^"']*\bhidden\b[^"']*["'][^>]*\bid=["']cloudOrgBox["']/i, "admin workspace hidden before authorization"],
      [/get_platform_subscription_dashboard/, "server-side platform owner authorization check"],
      [/admin_dispatch_restaurant_food_courier/, "guarded admin courier dispatch action"],
    ],
  },
];

let failures = 0;

for (const portal of portals) {
  const path = resolve(process.cwd(), portal.file);
  let html;
  try {
    html = readFileSync(path, "utf8");
  } catch (error) {
    console.error("FAIL", portal.file, "cannot read file:", error.message);
    failures++;
    continue;
  }

  if (!/<!doctype html/i.test(html)) {
    console.error("FAIL", portal.file, "missing HTML doctype");
    failures++;
  }
  if (!/\bdir=["']rtl["']/i.test(html)) {
    console.error("FAIL", portal.file, "missing RTL document direction");
    failures++;
  }

  const bodyClose = html.toLowerCase().lastIndexOf("</body>");
  const htmlClose = html.toLowerCase().lastIndexOf("</html>");
  if (bodyClose < 0 || htmlClose < bodyClose) {
    console.error("FAIL", portal.file, "invalid document closing structure");
    failures++;
  } else if (/<\s*(?:style|script)\\b/i.test(html.slice(htmlClose + 7))) {
    console.error("FAIL", portal.file, "style/script blocks must stay inside the HTML document");
    failures++;
  }
  if (portal.file === "courier.html" && html.includes("maaref-courier-map-only-v4")) {
    console.error("FAIL", portal.file, "obsolete map-only full-screen override is forbidden");
    failures++;
  }
  // Escaped newline text belongs in JavaScript strings, never in rendered HTML markup.
  const markupOnly = html.replace(/<script\b[^>]*>[\s\S]*?<\/script\s*>/gi, "");
  if (/\\n/.test(markupOnly)) {
    console.error("FAIL", portal.file, "contains a literal \\n sequence in rendered HTML markup");
    failures++;
  }

  for (const id of portal.required) {
    if (!html.includes('id="' + id + '"') && !html.includes("id='" + id + "'")) {
      console.error("FAIL", portal.file, "missing required element #" + id);
      failures++;
    }
  }

  if (!html.includes('maaref-talabat-simulation.js')) {
    console.error("FAIL", portal.file, "missing Talabat-style demo entry point");
    failures++;
  } else {
    try {
      const demoSource = readFileSync(resolve(process.cwd(), "maaref-talabat-simulation.js"), "utf8");
      new vm.Script(demoSource, { filename: "maaref-talabat-simulation.js" });
    } catch (error) {
      console.error("FAIL", portal.file, "Talabat demo asset is missing or has invalid JavaScript:", error.message);
      failures++;
    }
  }

  for (const [pattern, label] of portal.patterns || []) {
    if (!pattern.test(html)) {
      console.error("FAIL", portal.file, "missing", label);
      failures++;
    }
  }

  const scripts = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi)];
  let checked = 0;
  for (let index = 0; index < scripts.length; index++) {
    const attributes = scripts[index][1] || "";
    const source = scripts[index][2] || "";
    if (/\bsrc\s*=|type\s*=\s*["'](?:application\/json|application\/ld\+json|text\/template)["']/i.test(attributes)) continue;
    if (/\btype\s*=\s*["']module["']/i.test(attributes)) continue;
    if (!source.trim()) continue;
    try {
      new vm.Script(source, { filename: portal.file + "#inline-script-" + (index + 1) });
      checked++;
    } catch (error) {
      console.error("FAIL", portal.file, "inline script", index + 1, error.message);
      failures++;
    }
  }
  console.log((failures ? "CHECKED" : "PASS"), portal.file, "- syntax-checked", checked, "inline scripts");
}


const otpMigrationPath = resolve(process.cwd(), "supabase/migrations/20261230120000_harden_delivery_handoff_otp_attempts.sql");
try {
  const otpSql = readFileSync(otpMigrationPath, "utf8");
  for (const [pattern, label] of [
    [/failed_attempts integer not null default 0/, "OTP failed-attempt counter"],
    [/locked_until timestamptz/, "OTP lockout timestamp"],
    [/failed_attempts=v_attempts/, "atomic failed-attempt persistence"],
    [/interval '15 minutes'/, "temporary OTP lockout"],
    [/locked_until=case[\s\S]*?then null/, "OTP lockout clears only after expiry"],
    [/else public\.delivery_handoff_codes\.failed_attempts end/, "failed OTP attempts persist across code reissues"],
    [/v_old\.locked_until>now\(\)/, "lockout cannot be bypassed by immediate reissue"],
    [/invalid_code/, "structured invalid-code result"],
    [/returns jsonb language plpgsql security definer\s+set search_path=''/, "OTP request RPC uses an empty security-definer search path"],
    [/returns jsonb language plpgsql security definer\s+set search_path=''[\s\S]*?v_attempts:=least\(5,v_code.failed_attempts\+1\)/, "OTP proof RPC uses an empty search path and caps attempts"],
    [/revoke all on function public\.submit_delivery_handoff_proof\([\s\S]*?from public,anon,authenticated/, "OTP proof RPC privileges are reset before granting authenticated execution"],
    [/revoke all on function public\.request_delivery_handoff_code\(uuid,text\) from public,anon,authenticated/, "OTP request RPC privileges are reset before granting authenticated execution"],
  ]) {
    if (!pattern.test(otpSql)) {
      console.error("FAIL OTP migration draft missing", label);
      failures++;
    }
  }
  console.log("CHECKED OTP hardening migration draft - static contract checks only");
} catch (error) {
  console.error("FAIL OTP hardening migration draft unavailable:", error.message);
  failures++;
}

const offlineLocationMigrationPath = resolve(process.cwd(), "supabase/migrations/20261230130000_clear_platform_courier_location_when_offline.sql");
try {
  const offlineSql = readFileSync(offlineLocationMigrationPath, "utf8");
  for (const [pattern, label] of [
    [/public\.is_platform_courier_scheduled_now\(v_user\)/, "server-side platform courier schedule guard"],
    [/platform_courier_leave_requests/, "server-side approved leave guard"],
    [/current_latitude=case when excluded\.is_available then excluded\.current_latitude else null end/, "clear latitude when unavailable"],
    [/current_longitude=case when excluded\.is_available then excluded\.current_longitude else null end/, "clear longitude when unavailable"],
    [/current_city=case when excluded\.is_available then/, "clear city when unavailable"],
    [/set search_path=''/, "empty search_path on security definer RPC"],
  ]) {
    if (!pattern.test(offlineSql)) {
      console.error("FAIL offline-location migration missing", label);
      failures++;
    }
  }
  console.log("CHECKED offline-location privacy migration - static contract checks only");
} catch (error) {
  console.error("FAIL offline-location migration unavailable:", error.message);
  failures++;
}

const platformStatusMigrationPath = resolve(process.cwd(), "supabase/migrations/20261230140000_harden_platform_delivery_status_rpc.sql");
try {
  const statusSql = readFileSync(platformStatusMigrationPath, "utf8");
  for (const [pattern, label] of [
    [/public\.update_platform_delivery_status\([\s\S]*?set search_path=''/, "platform status RPC uses empty search_path"],
    [/v_a\.courier_user_id is distinct from v_user/, "only the assigned courier may update status"],
    [/for update/, "assignment row is locked during status transition"],
    [/delivery_handoff_proofs[\s\S]*?assignment_source='platform'/, "delivery requires platform handoff proof"],
    [/delivery_handoff_proofs[\s\S]*?courier_user_id=v_user/, "delivery proof belongs to the assigned courier"],
    [/p_next_status='picked_up' then[\s\S]*?تأكيد الاستلام من نقطة الالتقاط عبر GPS/, "status RPC cannot bypass GPS-verified pickup"],
    [/تسلسل حالة المهمة غير صحيح/, "invalid state transitions are rejected"],
    [/revoke all on function public\.update_platform_delivery_status\(uuid,text\)[\s\S]*?from public,anon,authenticated/, "platform status RPC grants are reset"],
    [/grant execute on function public\.update_platform_delivery_status\(uuid,text\)[\s\S]*?to authenticated/, "platform status RPC is granted only to authenticated"],
  ]){
    if (!pattern.test(statusSql)) {
      console.error("FAIL platform-status migration missing", label);
      failures++;
    }
  }
  console.log("CHECKED platform status RPC hardening migration - static contract checks only");
} catch (error) {
  console.error("FAIL platform-status hardening migration unavailable:", error.message);
  failures++;
}

const courierBuildPath = resolve(process.cwd(), ".github/workflows/build-courier-apk.yml");
try {
  const workflow = readFileSync(courierBuildPath, "utf8");
  for (const [pattern, label] of [
    [/pull_request:/, "courier APK build on pull requests"],
    [/class CourierLocationService extends Service/, "native foreground location service source"],
    [/class MainActivity extends BridgeActivity/, "native JavaScript bridge source"],
    [/FOREGROUND_SERVICE_LOCATION/, "Android location foreground-service permission"],
    [/android:foregroundServiceType="location"/, "location foreground-service manifest declaration"],
    [/catch\(Exception e\)\s*\{\s*\/\/ Fail closed[\s\S]*?return false;/, "native shift validation fails closed"],
    [/is_platform_courier_scheduled_now/, "native platform courier schedule validation"],
  ]) {
    if (!pattern.test(workflow)) {
      console.error("FAIL courier Android workflow missing", label);
      failures++;
    }
  }
  console.log("CHECKED courier Android workflow - static source checks only");
} catch (error) {
  console.error("FAIL courier Android workflow unavailable:", error.message);
  failures++;
}

if (failures) {
  console.error("Portal smoke checks failed:", failures);
  process.exitCode = 1;
} else {
  console.log("All three portal smoke checks passed.");
}
