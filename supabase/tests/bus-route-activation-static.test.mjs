import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const adminUi = readFileSync('bus-routes-admin.html', 'utf8');
const migration = readFileSync('supabase/migrations/20261206113000_bus_route_activation_readiness.sql', 'utf8');

assert.match(adminUi, /bus_admin_save_route'[\s\S]{0,500}?p_is_active:false/);
assert.match(adminUi, /bus_admin_set_route_active'[\s\S]{0,250}?p_is_active:!r\.is_active/);
assert.match(migration, /-- This save RPC never activates or deactivates/);
assert.match(migration, /values\([^;]*false,auth\.uid\(\)\)/);
assert.match(migration, /at least two active stops|v_stop_count<2/i);
assert.match(migration, /v_first\.stop_type not in \('boarding','both'\)/);
assert.match(migration, /v_last\.stop_type not in \('alighting','both'\)/);
assert.match(migration, /v_missing_fares>0/);
assert.match(migration, /platform_admin_audit_log/);
for (const signature of [
  'bus_admin_set_route_active(uuid, boolean)',
  'bus_admin_save_route_stop(uuid, integer, text, text, text, double precision, double precision, integer)',
  'bus_admin_save_segment_fare(uuid, uuid, uuid, numeric)',
  'bus_admin_delete_route_stop(uuid)',
  'bus_admin_save_route(uuid, text, text, boolean)',
  'bus_admin_set_route_direction(uuid, text, text, uuid)',
]) {
  assert.ok(migration.includes('REVOKE ALL ON FUNCTION public.' + signature), 'Missing explicit revoke for ' + signature);
  assert.ok(migration.includes('GRANT EXECUTE ON FUNCTION public.' + signature + ' TO authenticated'), 'Missing authenticated grant for ' + signature);
}


assert.match(migration, /v_route\.paired_route_id is not null and v_route\.paired_route_id is distinct from p_paired_route_id/);
assert.match(migration, /set paired_route_id=null[\s\S]*where id=v_route\.paired_route_id and paired_route_id=p_route_id/);
assert.match(migration, /v_pair\.paired_route_id is not null and v_pair\.paired_route_id is distinct from p_route_id/);

console.log('Bus route activation safeguards, reciprocal pairing, and administrative RPC grants verified.');

assert.match(adminUi, /newDistrictName/);
assert.match(adminUi, /const groups=new Map\(\)/);
assert.match(adminUi, /safe\(s\.district_name\).*safe\(s\.stop_name\)/);
assert.match(migration, /v_pair\.is_active and \([\s\S]*?v_pair\.paired_route_id is distinct from p_route_id/);
