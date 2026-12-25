import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const admin = readFileSync('admin.html', 'utf8');
const migration = readFileSync(
  'supabase/migrations/20261225193000_separate_notification_management_permission.sql',
  'utf8'
);

assert.match(admin, /value="notifications\.manage"/, 'admin UI must expose the dedicated permission');
assert.match(admin, /notifications\.manage':'إدارة إشعارات العملاء والبحث عن المستلمين'/, 'admin UI must label the dedicated permission');
assert.match(migration, /private\.has_platform_permission\('notifications\.manage'\)/, 'database migration must enforce notifications.manage');
assert.match(migration, /admin_set_platform_staff/, 'migration must update the owner-managed permission allowlist');
assert.match(migration, /admin_search_notification_recipients/, 'migration must protect recipient PII search');
assert.match(migration, /admin_send_platform_notification/, 'migration must protect broadcast sending');

console.log('PASS: notification management permission is wired in the admin UI and guarded in SQL.');
