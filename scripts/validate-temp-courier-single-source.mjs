import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';

const pages = ['customer.html', 'provider.html', 'admin.html', 'courier.html'];
const sharedModule = 'maaref-temp-courier.js';
const expectedSource = './maaref-temp-courier.js?v=20261229-single-source-1';
assert.ok(existsSync(sharedModule), 'shared temporary-courier module must exist');

for (const page of pages) {
  const html = readFileSync(page, 'utf8');
  const references = html.match(/<script\b[^>]*src=["'][^"']*maaref-temp-courier\.js(?:\?[^"']*)?["'][^>]*><\/script>/gi) || [];
  assert.equal(references.length, 1, page + ' must load the shared module exactly once');
  assert.ok(references[0].includes('src="' + expectedSource + '"'), page + ' must use the shared cache version');
  assert.ok(!html.includes('id="maarefTempCourierLauncher"'), page + ' must not embed a duplicate launcher');
  if (page === 'courier.html') {
    const dbBridge = html.indexOf('window.MAAREF_TEMP_DB=db');
    const moduleLoad = html.indexOf(expectedSource);
    assert.ok(dbBridge >= 0 && moduleLoad > dbBridge, 'courier.html must expose its Supabase client before loading the shared module');
  }
}

console.log('Temporary-courier single-source and cache-version checks passed for all four role pages.');


const shared = readFileSync(sharedModule, 'utf8');
assert.match(shared, /function queueOfflineLog\([\s\S]*?try\{localStorage\.setItem\(OFFLINE_LOG_KEY,JSON\.stringify\(q\)\);return true;\}catch\(e\)\{return false;\}/,
  'offline work logs must report when local storage is blocked');
assert.match(shared, /if\(queueOfflineLog\(btn\.dataset\.log,'task',t\)\)[\s\S]*?تعذر حفظ المهمة على الجهاز/,
  'offline task UI must not claim local persistence when storage is unavailable');
assert.match(shared, /try\{localStorage\.setItem\(OFFLINE_LOG_KEY,JSON\.stringify\(left\)\);\}[\s\S]*?catch\(e\)\{note\(/,
  'offline queue flush must tolerate browser storage failures');
