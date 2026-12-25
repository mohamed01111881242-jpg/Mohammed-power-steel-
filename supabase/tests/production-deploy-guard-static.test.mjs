import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const pages = readFileSync('.github/workflows/deploy-pages.yml', 'utf8');
const edge = readFileSync('.github/workflows/deploy-supabase-functions.yml', 'utf8');

assert.match(pages, /workflow_dispatch:[\s\S]*?confirm_deploy:[\s\S]*?required:\s*true/i);
assert.match(pages, /if:\s*\$\{\{\s*inputs\.confirm_deploy\s*==\s*'DEPLOY'\s*\}\}/);
assert.doesNotMatch(pages, /^\s{2}push:/m);
assert.match(edge, /workflow_dispatch:[\s\S]*?confirm_deploy:[\s\S]*?required:\s*true/i);
assert.match(edge, /if:\s*\$\{\{\s*github\.event_name\s*==\s*'workflow_dispatch'\s*&&\s*inputs\.confirm_deploy\s*==\s*'DEPLOY'\s*\}\}/);
assert.doesNotMatch(edge, /^\s{2}push:/m);
assert.doesNotMatch(edge, /deploy-supabase\.trigger/);

console.log('Production deployment workflows require explicit manual DEPLOY confirmation; push-triggered deployment is disabled.');
