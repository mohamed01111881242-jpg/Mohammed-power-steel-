import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const foundation = readFileSync('supabase/subscriptions.sql', 'utf8');
const policyMigration = readFileSync('supabase/migrations/20261127173046_subscription_policy_and_private_rls_helpers.sql', 'utf8');
const trialMigration = readFileSync('supabase/migrations/20261203110000_first_month_full_feature_trial.sql', 'utf8');
const quotaMigration = readFileSync('supabase/migrations/20261128225107_serialize_subscription_quota_checks.sql', 'utf8');
const docs = readFileSync('docs/subscriptions.md', 'utf8');

function functionBody(source, qualifiedName) {
  const escaped = qualifiedName.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const start = source.search(new RegExp('create\\s+(?:or\\s+replace\\s+)?function\\s+' + escaped + '\\b', 'i'));
  assert.notEqual(start, -1, `function ${qualifiedName} must exist`);
  const end = source.indexOf('$function$;', start);
  const alternateEnd = source.indexOf('$$;', start);
  const candidates = [end, alternateEnd].filter(index => index !== -1);
  assert.ok(candidates.length, `function ${qualifiedName} must have a complete body`);
  return source.slice(start, Math.min(...candidates));
}

const orgAccess = functionBody(trialMigration, 'public.get_organization_subscription_access');
assert.ok(orgAccess.includes('private.is_org_member(p_organization_id)'),
  'organization subscription access must require membership in the requested tenant');
assert.ok(orgAccess.includes("v_access := 'expired'"),
  'expired trial or paid access must fall back to the free plan');
assert.ok(orgAccess.includes("where code = 'free' and is_active = true"),
  'expired access must select the active free plan');

const platformDashboard = functionBody(trialMigration, 'public.get_platform_subscription_dashboard');
assert.ok(platformDashboard.includes('private.is_platform_admin()'),
  'platform-wide subscription dashboard must require platform owner membership');

const trialTrigger = functionBody(trialMigration, 'private.assign_first_month_full_trial');
assert.ok(trialTrigger.includes('new.id'),
  'trial assignment must bind to the organization being created');
assert.ok(trialTrigger.includes('on conflict (organization_id) do nothing'),
  'organization trial assignment must be idempotent');
assert.ok(trialTrigger.includes("interval '30 days'"),
  'first full-feature trial must last 30 days');

assert.match(foundation, /create policy "subscriptions_read_org_admins"[\s\S]*?for select to authenticated using \([\s\S]*?public\.is_platform_admin\(\)[\s\S]*?public\.has_org_role\(organization_id, array\['owner','admin'\]\)/i,
  'subscription rows must be readable only by platform admins or organization owners/admins');
assert.match(foundation, /create policy "payments_read_org_admins"[\s\S]*?for select to authenticated using \([\s\S]*?public\.is_platform_admin\(\)[\s\S]*?public\.has_org_role\(organization_id, array\['owner','admin'\]\)/i,
  'payment rows must be readable only by platform admins or organization owners/admins');
assert.match(foundation, /deliberately no authenticated insert\/update\/delete policy on subscriptions/i);
assert.match(foundation, /deliberately no client insert\/update\/delete policy on payment records/i);

assert.ok(policyMigration.includes('private.is_org_member(p_organization_id)'),
  'subscription access RPC must reject cross-tenant organization IDs');
assert.ok(quotaMigration.includes('pg_advisory_xact_lock(hashtextextended(v_org_id::text, 0))'),
  'subscription quota checks must serialize concurrent writes per organization');
assert.ok(docs.includes('تجربة كاملة لمدة 30 يومًا'),
  'subscription documentation must describe the 30-day first-month trial');
assert.ok(docs.includes('لا تُحذف المنشأة أو بياناتها أو سجل معاملاتها'),
  'subscription expiry must preserve organization data');

console.log('Subscription tenant isolation, owner-only platform dashboard, trial lifecycle, and server-controlled billing safeguards OK.');
