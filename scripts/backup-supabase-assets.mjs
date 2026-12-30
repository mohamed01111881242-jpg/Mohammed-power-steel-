#!/usr/bin/env node
// Read-only Supabase Storage object and Auth user inventory export.
// This contains personal data; encrypt the complete output before upload.
import { mkdir, writeFile } from "node:fs/promises";
import path from "node:path";
const required = ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY", "BACKUP_OUTPUT_DIR"];
for (const k of required) if (!process.env[k]) throw new Error("Missing " + k);
const base = process.env.SUPABASE_URL.replace(/\/$/, "");
const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
const root = path.resolve(process.env.BACKUP_OUTPUT_DIR);
const headers = { apikey: key, Authorization: "Bearer " + key };
async function call(url, init = {}) {
  const r = await fetch(url, { ...init, headers: { ...headers, ...(init.headers || {}) } });
  if (!r.ok) throw new Error("Supabase export HTTP " + r.status + " at " + new URL(url).pathname);
  return r;
}
const segment = s => {
  if (!s || s === "." || s === ".." || s.includes("/") || s.includes("\\")) throw new Error("Unsafe Storage path");
  return s;
};
const encPath = s => s.split("/").map(encodeURIComponent).join("/");
await mkdir(root, { recursive: true });
const manifest = { project_url: base, created_at: new Date().toISOString(), storage: { buckets: [], object_manifest: [], objects: 0, bytes: 0 }, auth: { users: 0, pages: 0, scope: "user records/metadata only; no passwords, sessions, MFA secrets, or Auth provider settings" } };
const br = await call(base + "/storage/v1/bucket");
const buckets = await br.json();
if (!Array.isArray(buckets)) throw new Error("Invalid bucket listing");
for (const b of buckets) {
  const bucket = segment(b.name);
  const dir = path.join(root, "storage", bucket);
  await mkdir(dir, { recursive: true });
  manifest.storage.buckets.push({ id: b.id ?? null, name: b.name, public: b.public ?? null, file_size_limit: b.file_size_limit ?? null, allowed_mime_types: b.allowed_mime_types ?? null, owner: b.owner ?? null, created_at: b.created_at ?? null, updated_at: b.updated_at ?? null });
  const pending = [""], seen = new Set();
  while (pending.length) {
    const prefix = pending.pop();
    if (seen.has(prefix)) continue;
    seen.add(prefix);
    let offset = 0;
    while (true) {
      const lr = await call(base + "/storage/v1/object/list/" + encodeURIComponent(bucket), { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ prefix, limit: 100, offset, sortBy: { column: "name", order: "asc" } }) });
      const entries = await lr.json();
      if (!Array.isArray(entries)) throw new Error("Invalid object list for bucket " + bucket);
      for (const e of entries) {
        const name = segment(e.name), objectPath = prefix ? prefix + name : name;
        if (e.id == null && e.metadata == null) { pending.push(objectPath + "/"); continue; }
        const obj = await call(base + "/storage/v1/object/authenticated/" + encodeURIComponent(bucket) + "/" + encPath(objectPath));
        const bytes = Buffer.from(await obj.arrayBuffer());
        const dest = path.join(dir, ...objectPath.split("/").map(segment));
        await mkdir(path.dirname(dest), { recursive: true });
        await writeFile(dest, bytes, { mode: 0o600 });
        manifest.storage.objects++; manifest.storage.bytes += bytes.length;\n        manifest.storage.object_manifest.push({ bucket, path: objectPath, size: bytes.length, metadata: e.metadata ?? null, created_at: e.created_at ?? null, updated_at: e.updated_at ?? null, last_accessed_at: e.last_accessed_at ?? null, id: e.id ?? null, version: e.version ?? null });
      }
      if (entries.length < 100) break;
      offset += entries.length;
    }
  }
}
const users = [], perPage = 1000, authDir = path.join(root, "auth");
await mkdir(authDir, { recursive: true });
for (let page = 1; ; page++) {
  const r = await call(base + "/auth/v1/admin/users?page=" + page + "&per_page=" + perPage);
  const payload = await r.json(), rows = Array.isArray(payload) ? payload : payload.users;
  if (!Array.isArray(rows)) throw new Error("Invalid Auth users response");
  users.push(...rows); manifest.auth.pages = page;
  if (rows.length < perPage) break;
  if (page >= 1000) throw new Error("Auth pagination safety limit reached");
}
await writeFile(path.join(authDir, "users.json"), JSON.stringify(users, null, 2), { mode: 0o600 });
manifest.auth.users = users.length;
await writeFile(path.join(root, "export-manifest.json"), JSON.stringify(manifest, null, 2), { mode: 0o600 });
console.log(JSON.stringify({ buckets: manifest.storage.buckets.length, objects: manifest.storage.objects, bytes: manifest.storage.bytes, auth_users: users.length, mode: "read-only" }));
