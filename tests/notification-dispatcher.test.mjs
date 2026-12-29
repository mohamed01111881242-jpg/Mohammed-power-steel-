import { readFileSync } from "node:fs";
import test from "node:test";
import assert from "node:assert/strict";

const source = readFileSync("supabase/functions/maaref-notification-dispatcher/index.ts", "utf8");

test("worker authentication retains verified JWT project and role checks", () => {
  assert.match(source, /bearerClaims\.role === "service_role"/);
  assert.match(source, /bearerClaims\.ref === "llkxjglbxxsrhagjfhqx"/);
  assert.match(source, /bearerClaims\.iss === "supabase"/);
  assert.match(source, /isSharedSecretCall/);
  assert.match(source, /input\.action === "auth-check"/);
});

test("expired processing leases recover, while exhausted attempts become terminal", () => {
  assert.match(source, /status: "failed", last_error: "Processing lease expired after maximum attempts"/);
  assert.match(source, /\.eq\("status", "processing"\)\.gte\("attempts", 5\)\.lte\("next_attempt_at", now\)/);
  assert.match(source, /status: "pending", next_attempt_at: now, last_error: "Recovered expired processing lease"/);
  assert.match(source, /\.eq\("status", "processing"\)\.lt\("attempts", 5\)\.lte\("next_attempt_at", now\)/);
});

test("claimed jobs receive a bounded five-minute lease", () => {
  assert.match(source, /status: "processing", attempts: Number\(job\.attempts \|\| 0\) \+ 1, next_attempt_at: new Date\(Date\.now\(\) \+ 5 \* 60_000\)/);
});

test("unknown channels fail closed rather than being marked sent", () => {
  assert.match(source, /else \{\s*throw new Error\("Unsupported notification channel"\);\s*\}/);
});

test("push opt-out, absent subscriptions, and WhatsApp consent remain enforced", () => {
  assert.match(source, /prefs\?\.push_enabled === false/);
  assert.match(source, /if \(!subscriptions\?\.length\)/);
  assert.match(source, /!prefs\?\.whatsapp_enabled \|\| !prefs\?\.whatsapp_phone \|\| !prefs\?\.whatsapp_consent_at/);
});

test("retry policy remains capped at five attempts with exponential backoff", () => {
  assert.match(source, /const attempts = Number\(job\.attempts \|\| 0\) \+ 1/);
  assert.match(source, /Math\.min\(60, 2 \*\* attempts\) \* 60_000/);
  assert.match(source, /attempts >= 5/);
});

test("critical queue state writes check returned database errors", () => {
  for (const marker of ["sentUpdateError", "failureUpdateError", "skipError", "deferError", "recoveryError", "exhaustedLeaseError"]) {
    assert.ok(source.includes(marker), `missing checked write result: ${marker}`);
  }
});


test("job claims use a compare-and-set guard so concurrent workers cannot claim the same pending row", () => {
  assert.match(source, /\.eq\("id", job\.id\)\.eq\("status", "pending"\)\.select\("id"\)\.maybeSingle\(\)/);
  assert.match(source, /if \(!lock\) continue/);
});

test("worker scans a bounded FIFO batch of due jobs", () => {
  assert.match(source, /\.eq\("status", "pending"\)\.lte\("next_attempt_at", now\)\.order\("created_at", \{ ascending: true \}\)\.limit\(80\)/);
});

test("unconfigured WhatsApp jobs are deferred without consuming a retry attempt", () => {
  assert.match(source, /status: "pending", attempts: Number\(job\.attempts \|\| 0\), next_attempt_at: new Date\(Date\.now\(\) \+ 60 \* 60_000\)/);
});


test("ambiguous provider outcomes are quarantined instead of automatically retried", () => {
  assert.match(source, /let providerAttempted = false/);
  assert.match(source, /providerAttempted = true;\s*await deliverPushFanout/);
  assert.match(source, /providerAttempted = true;\s*await sendWhatsApp/);
  assert.match(source, /const ambiguousProviderOutcome = providerAttempted && !definitelyRejected/);
  assert.match(source, /const terminal = ambiguousProviderOutcome \|\| attempts >= 5/);
  assert.match(source, /automatic retry suppressed pending reconciliation/);
});

test("errors before provider handoff remain eligible for bounded retry", () => {
  assert.match(source, /const ambiguousProviderOutcome = providerAttempted && !definitelyRejected/);
  assert.match(source, /status: terminal \? "failed" : "pending"/);
  assert.match(source, /next_attempt_at: terminal \? now : new Date/);
});
