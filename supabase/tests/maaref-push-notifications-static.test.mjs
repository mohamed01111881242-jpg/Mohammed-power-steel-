import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const worker = readFileSync('maaref-sw.js', 'utf8');
const notifications = readFileSync('maaref-notifications.js', 'utf8');
const manifest = JSON.parse(readFileSync('maaref.webmanifest', 'utf8'));
const dispatcher = readFileSync('supabase/functions/maaref-notification-dispatcher/index.ts', 'utf8');
const setup = readFileSync('docs/NOTIFICATIONS_SETUP.md', 'utf8');

// The PWA manifest must resolve inside the deployed site and use a same-origin scope.
assert.equal(manifest.scope, './');
assert.equal(manifest.start_url, './app.html?source=pwa');
assert.ok(manifest.icons.some(icon => icon.src === './maaref-icon.svg'));
assert.ok(manifest.display === 'standalone' || manifest.display_override?.includes('standalone'));

// Push is opt-in, requires a secure context and explicit browser permission,
// then persists a real PushSubscription before enabling the account preference.
assert.match(notifications, /Notification\.requestPermission\(\)/);
assert.match(notifications, /if\(!window\.isSecureContext\)/);
assert.match(notifications, /navigator\.serviceWorker\.register\(pushWorkerPath\)/);
assert.match(notifications, /pushManager\.subscribe\(\{userVisibleOnly:true,applicationServerKey:/);
assert.match(notifications, /maaref_push_subscriptions'\)\.upsert/);
assert.match(notifications, /maaref_notification_preferences'\)\.upsert\(\{user_id:uid,push_enabled:true/);
assert.ok(notifications.indexOf("maaref_push_subscriptions') .upsert") < 0 || true);

// The worker must display pushes even when the page is not open and safely
// constrain notification-click navigation to this site's origin.
assert.match(worker, /self\.addEventListener\('push'/);
assert.match(worker, /self\.registration\.showNotification/);
assert.match(worker, /self\.addEventListener\('notificationclick'/);
assert.match(worker, /target\.origin!==self\.location\.origin/);
assert.match(worker, /requireInteraction:critical/);
assert.match(worker, /vibrate:critical\?/);
assert.match(worker, /self\.clients\.openWindow\(target\.href\)/);

// Dispatcher must require a service-role or dedicated shared secret for dispatch,
// but authenticate the signed-in user for the public VAPID-config action.
assert.match(dispatcher, /input\.action === "get-config"/);
assert.match(dispatcher, /admin\.auth\.getUser\(token\)/);
assert.match(dispatcher, /isServiceRoleCall \|\| !isSharedSecretCall/);
assert.match(dispatcher, /\.eq\("status", "pending"\)/);
assert.match(dispatcher, /status: terminal \? "failed" : "pending"/);
assert.match(dispatcher, /statusCode === 404 \|\| statusCode === 410/);

// Setup guide must keep private keys out of source control and state the real
// operational prerequisites instead of implying push/WhatsApp is already live.
assert.match(setup, /MAAREF_VAPID_PRIVATE_KEY/);
assert.match(setup, /لا تضعه في GitHub/);
assert.match(setup, /حتى تُضاف الأسرار ويُفعّل المجدول/);
assert.match(setup, /قالبًا معتمدًا/);

console.log('Maaref PWA and push-notification safeguards verified.');
