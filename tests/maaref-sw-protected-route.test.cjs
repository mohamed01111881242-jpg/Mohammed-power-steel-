'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const source = fs.readFileSync('maaref-sw.js', 'utf8');
const handlers = new Map();
const puts = [];
const cacheMatches = [];
let fetchMode = 'online';
const origin = 'https://maaref.invalid';
const scope = origin + '/';

const cache = {
  async put(request, response) { puts.push({ request, response }); },
  async add() {},
};
const caches = {
  async open() { return cache; },
  async match(key) { cacheMatches.push(String(key)); return { offlineShell: true }; },
  async keys() { return ['maaref-shell-v7', 'maaref-shell-v8']; },
  async delete() { return true; },
};
const self = {
  location: { origin },
  registration: { scope, async showNotification() {} },
  clients: { async claim() {}, async matchAll() { return []; } },
  skipWaiting: async () => {},
  addEventListener(type, handler) { handlers.set(type, handler); },
};
const context = {
  self, caches, URL, Response,
  fetch: async (request, options) => {
    if (fetchMode === 'offline') throw new Error('offline');
    return { ok: true, clone() { return { cached: true }; }, request, options };
  },
  Date, console,
};
vm.runInNewContext(source, context, { filename: 'maaref-sw.js' });
const fetchHandler = handlers.get('fetch');
assert.equal(typeof fetchHandler, 'function', 'service worker fetch handler must register');

async function navigate(path) {
  let responsePromise;
  const request = { method: 'GET', mode: 'navigate', url: origin + path };
  fetchHandler({ request, respondWith(promise) { responsePromise = promise; } });
  assert.ok(responsePromise, 'navigation request must be intercepted');
  return await responsePromise;
}

(async () => {
  fetchMode = 'online';
  puts.length = 0;
  const protectedResponse = await navigate('/admin.html');
  assert.equal(protectedResponse.ok, true, 'online protected portal should be served from network');
  assert.equal(protectedResponse.options.cache, 'no-store', 'protected portal must bypass HTTP cache');
  assert.equal(puts.length, 0, 'protected portal must never be written to Cache API');

  fetchMode = 'offline';
  cacheMatches.length = 0;
  const offlineResponse = await navigate('/courier.html');
  assert.equal(offlineResponse.offlineShell, true, 'offline protected portal should fall back to public login shell');
  assert.ok(cacheMatches.some(key => key.includes('index.html')), 'offline protected route must request public index shell');
  assert.ok(!cacheMatches.some(key => key.includes('courier.html')), 'offline protected route must not read a cached courier page');

  fetchMode = 'online';
  puts.length = 0;
  const publicResponse = await navigate('/customer.html');
  assert.equal(publicResponse.ok, true, 'public customer portal should be served');
  assert.equal(puts.length, 1, 'public navigation may be cached');

  console.log('PASS: protected portals are network-only and fall back to public shell offline');
  console.log('PASS: public customer navigation remains cacheable');
})().catch(error => { console.error(error); process.exitCode = 1; });
