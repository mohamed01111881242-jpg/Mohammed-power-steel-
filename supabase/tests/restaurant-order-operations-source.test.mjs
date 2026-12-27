import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const sql = readFileSync('supabase/recovered-migrations/20261214084519_restaurant_order_operations_and_dashboard.sql', 'utf8');
const restaurant = readFileSync('restaurant.html', 'utf8');
const customerTracking = readFileSync('supabase/migrations/20261216120625_customer_food_order_delivery_tracking.sql', 'utf8');

test('recovered restaurant operations schema has the expected stages and bounds', () => {
  assert.match(sql, /create table if not exists public\\.restaurant_order_operations/i);
  assert.match(sql, /status in \\('confirmed','preparing','ready'\\)/i);
  assert.match(sql, /prep_minutes between 5 and 240/i);
  assert.match(sql, /kitchen_note text not null default '' check \\(char_length\\(kitchen_note\\) <= 1000\\)/i);
});

test('restaurant operations are read through manager-scoped RLS and not direct client writes', () => {
  assert.match(sql, /private\\.has_org_role\\(restaurant_organization_id,array\\['owner','admin','manager'\\]\\)/i);
  assert.match(sql, /revoke insert, update, delete on public\\.restaurant_order_operations from anon, authenticated/i);
  assert.match(sql, /grant select on public\\.restaurant_order_operations to authenticated/i);
});

test('restaurant dashboard RPCs scope reads and updates to accepted orders for the selected restaurant', () => {
  assert.match(sql, /create or replace function public\\.list_restaurant_orders\\(/i);
  assert.match(sql, /accepted\\.provider_organization_id=p_restaurant_organization_id/i);
  assert.match(sql, /accepted\\.status='accepted'/i);
  assert.match(sql, /create or replace function public\\.update_restaurant_order_stage\\(/i);
  assert.match(sql, /r\\.targeted_provider_organization_id=p_restaurant_organization_id/i);
});

test('kitchen stages can only advance confirmed -> preparing -> ready', () => {
  assert.match(sql, /v_current='confirmed' and v_next='preparing'/i);
  assert.match(sql, /v_current='preparing' and v_next='ready'/i);
  assert.match(sql, /Order stage can only move forward/i);
});

test('restaurant UI uses the recovered dashboard and stage-update RPC contracts', () => {
  assert.match(restaurant, /db\\.rpc\\('list_restaurant_orders'/);
  assert.match(restaurant, /db\\.rpc\\('update_restaurant_order_stage'/);
  assert.match(restaurant, /\\['owner','admin','manager'\\]\\.includes\\(current\\.member_role\\)/);
});

test('customer progress RPC reads the same restaurant operation record', () => {
  assert.match(customerTracking, /left join public\\.restaurant_order_operations op/i);
  assert.match(customerTracking, /op\\.status/);
  assert.match(customerTracking, /op\\.prep_minutes/);
  assert.match(customerTracking, /op\\.updated_at/);
});
