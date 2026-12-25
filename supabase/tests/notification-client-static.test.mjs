import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const client = readFileSync('maaref-notifications.js', 'utf8');

assert.match(client, /client\.functions\.invoke\('maaref-notification-dispatcher',\{body:\{action:'get-config'\}\}\)/, 'client must fetch VAPID config through authenticated Edge Function');
assert.match(client, /Notification\.requestPermission\(\)/, 'push subscription must request browser permission');
assert.match(client, /navigator\.serviceWorker\.register\(pushWorkerPath\)/, 'push subscription must register the Maaref service worker');
assert.match(client, /swReg\.pushManager\.subscribe\(\{userVisibleOnly:true,applicationServerKey:/, 'push subscription must use userVisibleOnly and the VAPID public key');
assert.match(client, /from\('maaref_push_subscriptions'\)\.upsert\(\{user_id:uid,endpoint:json\.endpoint,p256dh:json\.keys\?\.p256dh,auth_secret:json\.keys\?\.auth/, 'subscription must be stored for the authenticated user');
assert.match(client, /push_enabled:true,updated_at:new Date\(\)\.toISOString\(\)/, 'push preference must only be enabled after subscription save');
assert.match(client, /if\(pushEnabled\)[\s\S]*if\(pushError\|\|!pushRows\?\.length\)/, 'settings must fail closed when no device subscription exists');
assert.match(client, /whatsapp_consent_at:wa\?new Date\(\)\.toISOString\(\):null/, 'WhatsApp consent must be explicit and timestamped');
assert.match(client, /message\.textContent=/, 'notification toast must render user content as text, not HTML');

console.log('PASS: notification client requires authenticated VAPID config, device permission, service-worker subscription, and explicit WhatsApp consent.');
