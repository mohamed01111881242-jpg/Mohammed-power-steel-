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
  return { id: user.id, token: session.access_token };
}
function psql(sql) {
  const r = spawnSync("psql", [DB_URL, "-X", "-v", "ON_ERROR_STOP=1", "-c", sql], { encoding: "utf8" });
  if (r.status !== 0) throw new Error(r.stderr || r.stdout);
}
async function deleteUser(id) {
  if (!id) return;
  const r = await api(`/auth/v1/admin/users/${id}`, { method: "DELETE", key: SERVICE_ROLE_KEY, bearer: SERVICE_ROLE_KEY });
  if (![200, 204].includes(r.status)) process.stderr.write(`WARN cleanup user ${id}: HTTP ${r.status}\n`);
}

const suffix = randomUUID().slice(0, 10);
let owner, nonOwner, server, browser;
let runtime;
const root = resolve(".");
try {
  owner = await createUser("owner", suffix);
  nonOwner = await createUser("nonowner", suffix);
  psql(`insert into public.platform_admins(user_id, note) values ('${owner.id}'::uuid, 'disposable browser integration test') on conflict (user_id) do nothing;`);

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
  runtime = { apiUrl: API_URL, anonKey: ANON_KEY, accessToken: owner.token, userId: owner.id };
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

  runtime = { ...runtime, accessToken: nonOwner.token, userId: nonOwner.id };
  await page.reload();
  await page.locator("#ownerLiveLoad-dashboard").click();
  await page.waitForFunction(() => document.getElementById("ownerLiveResult-dashboard")?.dataset.loaded === "false");
  assert.match(await page.locator("#ownerLiveStatus").textContent(), /OWNER_FORBIDDEN/);
  console.log("PASS browser non-owner denied by live local PostgREST RPC (42501).");
  console.log("PASS real Chromium-to-local-Supabase owner read integration.");
  console.log("PASS actual commercial owner command-center page reads all five panels in isolated mode.");
} finally {
  if (browser) await browser.close();
  if (server) await new Promise((done) => server.close(done));
  if (owner?.id) {
    try { psql(`delete from public.platform_admins where user_id = '${owner.id}'::uuid;`); }
    catch (e) { process.stderr.write(`WARN owner row cleanup: ${e.message}\n`); }
  }
  await Promise.all([deleteUser(owner?.id), deleteUser(nonOwner?.id)]);
}
