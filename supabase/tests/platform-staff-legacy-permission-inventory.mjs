import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const root = 'supabase/migrations';
const sqlFiles = [];
function collect(directory) {
  for (const entry of readdirSync(directory, { withFileTypes: true })) {
    const fullPath = join(directory, entry.name);
    if (entry.isDirectory()) collect(fullPath);
    else if (entry.isFile() && entry.name.endsWith('.sql')) sqlFiles.push(fullPath);
  }
}
collect(root);
assert.ok(sqlFiles.length > 0, 'migration inventory must find SQL migrations');

const pattern = /admin_check_platform_permission\s*\(\s*'([^']+)'|has_platform_permission\s*\(\s*'([^']+)'/ig;
const inventory = [];
for (const file of sqlFiles.sort()) {
  const source = readFileSync(file, 'utf8');
  const lines = source.split(/\r?\n/);
  let currentFunction = '(outside function)';
  for (let index = 0; index < lines.length; index += 1) {
    const declaration = lines[index].match(/create\s+(?:or\s+replace\s+)?function\s+([a-z0-9_.]+)/i);
    if (declaration) currentFunction = declaration[1];
    pattern.lastIndex = 0;
    let match;
    while ((match = pattern.exec(lines[index])) !== null) {
      inventory.push({
        file,
        line: index + 1,
        function: currentFunction,
        permission: match[1] ?? match[2] ?? '(dynamic argument)',
        helper: match[1] ? 'admin_check_platform_permission' : 'has_platform_permission',
      });
    }
  }
}
console.log(`Scanned ${sqlFiles.length} SQL migrations; found ${inventory.length} literal legacy permission checks.`);
for (const item of inventory) {
  console.log(`${item.file}:${item.line} | ${item.function} | ${item.helper}('${item.permission}')`);
}
