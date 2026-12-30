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

const inventory = [];
const helperPattern = /\b(admin_check_platform_permission|has_platform_permission)\s*\(\s*([^)]*)\)/ig;
const functionPattern = /create\s+(?:or\s+replace\s+)?function\s+([a-z0-9_.]+)/ig;
for (const file of sqlFiles.sort()) {
  const source = readFileSync(file, 'utf8');
  const declarations = [...source.matchAll(functionPattern)].map(match => ({
    index: match.index ?? 0,
    name: match[1],
  }));
  helperPattern.lastIndex = 0;
  let match;
  while ((match = helperPattern.exec(source)) !== null) {
    const owner = declarations.filter(item => item.index <= match.index).at(-1);
    const argument = match[2].trim();
    const literal = argument.match(/^'([^']+)'/);
    const line = source.slice(0, match.index).split(/\r?\n/).length;
    inventory.push({
      file,
      line,
      function: owner?.name ?? '(outside function)',
      permission: literal?.[1] ?? `dynamic: ${argument.slice(0, 80)}`,
      helper: match[1],
    });
  }
}
console.log(`Scanned ${sqlFiles.length} SQL migrations; found ${inventory.length} legacy permission helper calls.`);
for (const item of inventory) {
  console.log(`${item.file}:${item.line} | ${item.function} | ${item.helper}('${item.permission}')`);
}
