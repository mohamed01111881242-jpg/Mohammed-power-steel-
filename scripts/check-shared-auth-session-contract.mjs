import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const [shell, market, bus] = await Promise.all([
  readFile(new URL('../app.html', import.meta.url), 'utf8'),
  readFile(new URL('../customer.html', import.meta.url), 'utf8'),
  readFile(new URL('../bus.html', import.meta.url), 'utf8'),
]);

function config(source, name) {
  const match = source.match(new RegExp("const\\s+" + name + "\\s*=\\s*['\"]([^'\"]+)['\"]"));
  assert.ok(match, name + ' must be declared');
  return match[1];
}

assert.equal(config(market, 'SUPABASE_URL'), config(bus, 'SUPABASE_URL'),
  'Market and bus must use the same Supabase project.');
assert.equal(config(market, 'SUPABASE_PUBLISHABLE_KEY'), config(bus, 'SUPABASE_PUBLISHABLE_KEY'),
  'Market and bus must use the same publishable key.');
assert.match(market, /createClient\?\.\(\s*SUPABASE_URL\s*,\s*SUPABASE_PUBLISHABLE_KEY\s*\)/,
  'Market must use the shared default Supabase auth storage configuration.');
assert.match(bus, /createClient\(\s*SUPABASE_URL\s*,\s*SUPABASE_PUBLISHABLE_KEY\s*\)/,
  'Bus must use the shared default Supabase auth storage configuration.');
assert.match(shell, /bus:\s*\{src:\s*'\.\/bus\.html'/,
  'Unified app must route the bus tab to the same-origin bus page.');
assert.match(shell, /home:\s*\{src:\s*'\.\/customer\.html'/,
  'Unified app must route the market tab to the same-origin customer page.');
assert.match(market, /signOut\(\{\s*scope:\s*'local'\s*\}\)/,
  'Market logout must remain local to this browser session.');
assert.match(bus, /signOut\(\{\s*scope:\s*'local'\s*\}\)/,
  'Bus logout must match market local logout.');
assert.match(market, /auth\.onAuthStateChange\(/,
  'Market must react to Supabase auth state changes.');
assert.match(bus, /auth\.onAuthStateChange\(/,
  'Bus must react to Supabase auth state changes.');

console.log('Shared auth structural contract OK: same project/key, default shared storage, same-origin routes, local logout, and auth listeners.');
console.log('NOTE: This is a source-level guard, not a live browser/session propagation test.');
