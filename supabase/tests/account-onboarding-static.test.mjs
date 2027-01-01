import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (path) => readFileSync(path, 'utf8');
const customer = read('customer.html');
const provider = read('provider.html');
const courier = read('courier.html');
const inviteMigration = read('supabase/migrations/20261206001459_courier_registration_codes_weekly_start_location_and_attendance.sql');

function has(source, pattern, message) {
  assert.match(source, pattern, message);
}

// All three public entry points must use the configured public client key, never a service-role key.
for (const [name, source] of [['customer', customer], ['provider', provider], ['courier', courier]]) {
  assert.match(source, /SUPABASE_(?:PUBLISHABLE|ANON)_KEY\s*=/, `${name}: configured public Supabase key is present`);
  assert.doesNotMatch(source, /service_role|sb_secret_[A-Za-z0-9_-]+/i, `${name}: no server secret is embedded in browser code`);
}

// Customer: email/password only; customer organization lookup and creation are scoped to the signed-in user.
has(customer, /async function signUpCustomer\s*\([\s\S]*?db\.auth\.signUp\(\{email,password/, 'customer signup uses email/password');
has(customer, /async function signInCustomer\s*\([\s\S]*?db\.auth\.signInWithPassword\(\{email,password\}\)/, 'customer login uses password authentication');
has(customer, /async function ensureCustomerOrg\s*\([\s\S]*?\.eq\('user_id',ownerId\)[\s\S]*?\.eq\('organizations\.account_type','customer'\)/, 'customer organization lookup is scoped to the authenticated user and customer type');
has(customer, /create_organization_with_owner[\s\S]*?p_account_type:'customer'/, 'customer organization is created through the owner RPC as customer type');
has(customer, /customerOrgUserId===ownerId/, 'customer organization cache is keyed by authenticated user');

// Restaurant orders from the customer request form must exit to the dedicated atomic checkout
// before the legacy multi-write service request path can run.
const foodCheckoutRedirect = customer.indexOf("window.location.href='./restaurant-checkout.html';");
const legacyRequestInsert = customer.indexOf("db.from('service_requests').insert", foodCheckoutRedirect);
assert.ok(foodCheckoutRedirect >= 0 && legacyRequestInsert > foodCheckoutRedirect,
  'customer restaurant orders redirect to atomic checkout before any legacy service-request insert');
has(customer, /if\(kind==='food_order'\)\{[\s\S]{0,500}window\.location\.href='\.\/restaurant-checkout\.html';[\s\S]{0,120}return;/,
  'customer food-order submission returns immediately after routing to atomic checkout');

// Provider: membership rows are loaded only for the current user and the account types are allowlisted.
has(provider, /async function signUpProvider\s*\([\s\S]*?db\.auth\.signUp\(\{email,password/, 'provider signup uses email/password');
has(provider, /async function signInProvider\s*\([\s\S]*?db\.auth\.signInWithPassword\(\{email,password\}\)/, 'provider login uses password authentication');
has(provider, /from\('memberships'\)[\s\S]*?\.eq\('user_id',user\.id\)/, 'provider memberships are scoped to current user');
has(provider, /const providerTypes=\['company','contractor','workshop','factory','professional','supplier','restaurant','delivery_company'\]/, 'provider organization types are explicitly allowlisted');
has(provider, /function canAdminOrganization\(\)\{return orgs\.some\(o=>\['owner','admin'\]\.includes\(o\.role\)\);\}/, 'provider admin capability is limited to owner/admin');
has(provider, /function canManageBusiness\(\)\{return orgs\.some\(o=>\['owner','admin','manager'\]\.includes\(o\.role\)\);\}/, 'provider management capability is limited to owner/admin/manager');

// Courier: the browser validates invitation format, but the database trigger is the authority that claims it.
has(courier, /\^MRF-\[A-F0-9\]\{20\}\$/, 'courier signup validates the invitation-code format');
has(courier, /db\.auth\.signUp\(\{email,password,options:\{emailRedirectTo:[\s\S]*?courier_invite_code:code/, 'courier signup submits the invitation code for server-side validation');
has(courier, /list_my_delivery_company_memberships/, 'courier workspace obtains company memberships from the authenticated RPC');
has(courier, /\.eq\('user_id',user\.id\)\.eq\('member_role','staff'\)/, 'courier fallback membership lookup is scoped to the current user and staff role');

has(inviteMigration, /after insert on auth\.users[\s\S]*?execute function private\.claim_courier_registration_code_on_signup\(\)/, 'courier invite validation is enforced by an auth.users trigger');
has(inviteMigration, /where c\.code_hash=v_hash and c\.used_at is null and c\.expires_at>now\(\)[\s\S]*?for update/, 'invite claim checks hash, unused state, expiry, and locks the code row');
has(inviteMigration, /insert into public\.memberships\(organization_id,user_id,member_role\) values\(v_org,new\.id,'staff'\)/, 'company invite creates staff membership, not an owner/admin role');
has(inviteMigration, /insert into public\.delivery_courier_presence\(organization_id,user_id,is_available\)[\s\S]*?values\(v_org,new\.id,false\)/, 'new company courier starts unavailable');
has(inviteMigration, /update public\.courier_registration_codes set used_by=new\.id,used_at=now\(\) where code_hash=v_hash and used_at is null/, 'invite code is consumed once');
has(inviteMigration, /if p_source='platform' then[\s\S]*?private\.is_platform_admin\(\)/, 'platform invite creation requires platform admin');
has(inviteMigration, /private\.has_org_role\(p_organization_id,array\['owner','admin','manager'\]\)/, 'company invite creation requires company management role');
has(inviteMigration, /where id=p_organization_id and account_type='delivery_company'/, 'company invitation is restricted to delivery companies');

console.log('Account onboarding static safeguards passed: customer, provider, courier, invitation validation, and role boundaries.');
