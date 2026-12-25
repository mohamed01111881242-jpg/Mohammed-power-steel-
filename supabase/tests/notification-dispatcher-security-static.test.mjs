import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const source = readFileSync('supabase/functions/maaref-notification-dispatcher/index.ts', 'utf8');

assert.match(source, /input\.action === "get-config"/, 'public config action must be explicit');
assert.match(source, /admin\.auth\.getUser\(token\)/, 'VAPID public config must require a valid authenticated user');
assert.match(source, /MAAREF_VAPID_PUBLIC_KEY[\s\S]*MAAREF_VAPID_PRIVATE_KEY[\s\S]*MAAREF_VAPID_SUBJECT/, 'push config must fail closed when any VAPID secret is absent');
assert.match(source, /input\.action !== "dispatch" && input\.action !== "auth-check"/, 'worker actions must be explicitly allow-listed');
assert.match(source, /bearerClaims\.role === "service_role"/, 'worker bearer must carry the service_role claim');
assert.match(source, /bearerClaims\.iss === "supabase"/, 'worker bearer issuer must be Supabase');
assert.match(source, /bearerClaims\.ref === "llkxjglbxxsrhagjfhqx"/, 'worker bearer must belong to the configured Maaref project');
assert.match(source, /Number\(bearerClaims\.exp \|\| 0\) \* 1000 > Date\.now\(\)/, 'worker bearer must not be expired');
assert.match(source, /expectedSecret && suppliedSecret && suppliedSecret === expectedSecret/, 'optional shared-secret authentication must compare exact configured values');
assert.match(source, /if \(!isServiceRoleCall && !isSharedSecretCall\) return json\(\{ error: "Forbidden" \}, 403\)/, 'worker must reject unauthenticated dispatch calls');
assert.match(source, /input\.action === "auth-check"/, 'worker must expose a non-mutating authentication/database health probe');
assert.match(source, /pending_queue_visible/, 'auth-check must report queue visibility without exposing queue contents');
assert.match(source, /\.eq\("status", "pending"\)[\s\S]*\.limit\(80\)/, 'dispatcher must process a bounded pending batch');
assert.match(source, /\.eq\("id", job\.id\)\.eq\("status", "pending"\)/, 'job claim must be conditional on pending status to avoid duplicate processing');

console.log('PASS: deployed notification dispatcher source retains authenticated config, project-bound service-role verification, bounded idempotent dispatch, and an auth-check probe.');
