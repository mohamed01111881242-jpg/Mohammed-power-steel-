import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';

const pages = ['customer.html', 'provider.html', 'admin.html', 'courier.html'];
const sharedModule = 'maaref-temp-courier.js';
assert.ok(existsSync(sharedModule), 'shared temporary-courier module must exist');

for (const page of pages) {
  const html = readFileSync(page, 'utf8');
  const references = html.match(/<script\\b[^>]*src=["'][^"']*maaref-temp-courier\\.js(?:\\?[^"']*)?["'][^>]*><\\/script>/gi) || [];
  assert.equal(references.length, 1, page + ' must load the shared module exactly once');
  assert.ok(!html.includes('id="maarefTempCourierLauncher"'), page + ' must not embed a duplicate launcher');
  if (page === 'courier.html') {
    const dbBridge = html.indexOf('window.MAAREF_TEMP_DB=db');
    const moduleLoad = html.indexOf('maaref-temp-courier.js');
    assert.ok(dbBridge >= 0 && moduleLoad > dbBridge, 'courier.html must expose its Supabase client before loading the shared module');
  }
}

console.log('Temporary-courier single-source checks passed for all four role pages.');
