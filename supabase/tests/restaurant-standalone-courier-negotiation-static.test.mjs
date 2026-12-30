import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const sql = readFileSync('supabase/migrations/20261230160000_restaurant_standalone_courier_price_negotiation.sql', 'utf8');
assert.match(sql, /create table if not exists public\.restaurant_courier_area_tariffs/);
assert.match(sql, /create table if not exists public\.restaurant_courier_requests/);
assert.match(sql, /destination_latitude double precision/);
assert.match(sql, /check \(\(destination_latitude is null\) = \(destination_longitude is null\)\)/,
  'Destination GPS must be optional but latitude/longitude must be supplied as a pair');
assert.match(sql, /create or replace function public\.create_restaurant_standalone_courier_request/);
assert.match(sql, /No active tariff is configured for this destination area/,
  'A missing tariff must fail safely rather than invent a price');
assert.match(sql, /create or replace function public\.counter_restaurant_courier_price/);
assert.match(sql, /create or replace function public\.decide_restaurant_courier_counter_price/);
assert.match(sql, /status='accepted',selected_courier_user_id=v_offer\.courier_user_id/);
assert.match(sql, /create or replace function public\.list_available_restaurant_courier_requests/);
assert.match(sql, /pr\.last_seen_at>now\(\)-interval '3 minutes'/,
  'Courier availability must use a fresh GPS heartbeat');
assert.match(sql, /create table if not exists public\\.restaurant_courier_assignments/,
  'Agreed requests need a dedicated assignment record');
assert.match(sql, /insert into public\\.restaurant_courier_assignments\\(request_id,courier_user_id,status\\)[\\s\\S]*values\\(p_request_id,v_offer\\.courier_user_id,'assigned'\\)/,
  'Assignment must be created in the accepted-price branch');
assert.match(sql, /create or replace function public\\.update_my_restaurant_courier_assignment/,
  'The assigned courier must update delivery progress through a secure RPC');
assert.match(sql, /A saved and accurate restaurant pickup location is required/,
  'Standalone requests must use the saved restaurant pickup location');
console.log('Standalone restaurant courier negotiation safeguards OK.');
