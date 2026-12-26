import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const aiNegotiatorSource = readFileSync('supabase/functions/ai-negotiator/index.ts', 'utf8');
const platformAssistantSource = readFileSync('supabase/functions/platform-assistant/index.ts', 'utf8');
const worker = readFileSync('maaref-sw.js', 'utf8');
const notifications = readFileSync('maaref-notifications.js', 'utf8');
const manifest = JSON.parse(readFileSync('maaref.webmanifest', 'utf8'));
const dispatcher = readFileSync('supabase/functions/maaref-notification-dispatcher/index.ts', 'utf8');
const routeQuote = readFileSync('supabase/functions/delivery-route-quote/index.ts', 'utf8');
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
assert.match(dispatcher, /if \(!isServiceRoleCall && !isSharedSecretCall\)/);
assert.match(dispatcher, /\.eq\("status", "pending"\)/);
assert.match(dispatcher, /status: terminal \? "failed" : "pending"/);
assert.match(dispatcher, /statusCode === 404 \|\| statusCode === 410/);

// Setup guide must keep private keys out of source control and state the real
// operational prerequisites instead of implying push/WhatsApp is already live.
assert.match(setup, /MAAREF_VAPID_PRIVATE_KEY/);
assert.match(setup, /لا تضعه في GitHub/);
assert.match(setup, /حتى تُضاف الأسرار ويُفعّل المجدول/);
assert.match(setup, /اعتماد القالب/);

console.log('Maaref PWA and push-notification safeguards verified.');

 
// Dispatcher hardening: authorization comparisons are constant-time, notification
// navigation is same-origin relative-only, and WhatsApp calls have bounded timeouts.
assert.match(dispatcher, /function constantTimeEquals/);
assert.match(dispatcher, /constantTimeEquals\(bearerToken, serviceRoleKey\)/);
assert.match(dispatcher, /constantTimeEquals\(suppliedSecret, expectedSecret\)/);
assert.match(dispatcher, /function safeTargetPath/);
assert.match(dispatcher, /raw\.startsWith\("\/\/"\)/);
assert.ok(dispatcher.includes("raw.includes("));
assert.match(dispatcher, /function buildWhatsAppTargetUrl/);
assert.match(dispatcher, /base\.protocol !== "https:"/);
assert.match(dispatcher, /safeTargetPath\(notification\.target_path\)/);
assert.match(dispatcher, /signal: AbortSignal\.timeout\(12000\)/);
assert.doesNotMatch(dispatcher, /WhatsApp API returned HTTP \$\{response\.status\}: \$\{\(await response\.text\(\)\)/);
assert.match(dispatcher, /provider details were omitted/);

 
// Delivery route coordinates are validated as finite latitude/longitude values
// before any external routing request is constructed.
assert.match(routeQuote, /Number\.isFinite\(value\)/);
assert.match(routeQuote, /\[pickupLatitude, -90, 90\]/);
assert.match(routeQuote, /\[dropoffLatitude, -90, 90\]/);
assert.match(routeQuote, /\[pickupLongitude, -180, 180\]/);
assert.match(routeQuote, /\[dropoffLongitude, -180, 180\]/);
assert.match(routeQuote, /if \(!coordinatesAreValid\)/);


// Production-readiness guards: atomic per-user AI limits and recoverable,
// leased notification jobs with per-subscription sent markers.
assert.match(dispatcher, /lease_expires_at/);
assert.match(dispatcher, /status\.eq\.processing/);
assert.match(dispatcher, /maaref_notification_push_deliveries/);
assert.match(dispatcher, /priorDelivery\?\.status === "sent"/);
assert.match(dispatcher, /status: "sent", sent_at:/);
assert.match(aiNegotiatorSource, /consume_maaref_ai_rate_limit/);
assert.match(platformAssistantSource, /consume_maaref_ai_rate_limit/);
assert.match(aiNegotiatorSource, /p_limit: 20, p_window_seconds: 60/);
assert.match(platformAssistantSource, /p_limit: 30, p_window_seconds: 60/);
assert.match(aiNegotiatorSource, /ai_rate_limited/);
assert.match(platformAssistantSource, /ai_rate_limited/);
