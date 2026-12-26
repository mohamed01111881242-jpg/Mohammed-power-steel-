import fs from "node:fs";
import path from "node:path";

const pages = [
  "customer.html",
  "provider.html",
  "courier.html",
  "admin.html",
  "bus.html",
  "bus-routes-admin.html",
];

const referenced = new Map();
for (const file of pages) {
  const source = fs.readFileSync(file, "utf8");
  for (const match of source.matchAll(/\.rpc\(\s*["']([^"']+)["']/g)) {
    const name = match[1];
    if (!referenced.has(name)) referenced.set(name, new Set());
    referenced.get(name).add(file);
  }
}

function collectSqlFiles(directory) {
  if (!fs.existsSync(directory)) return [];
  return fs.readdirSync(directory, { withFileTypes: true }).flatMap((entry) => {
    const full = path.join(directory, entry.name);
    return entry.isDirectory() ? collectSqlFiles(full) : entry.isFile() && entry.name.endsWith(".sql") ? [full] : [];
  });
}

const declared = new Set();
const declaration = /\bcreate\s+(?:or\s+replace\s+)?function\s+(?:(?:"?public"?)\s*\.\s*"?([a-z_][a-z0-9_]*)"?|(?! "?[a-z_][a-z0-9_]*"?\s*\.)"?([a-z_][a-z0-9_]*)"?)/gi;
for (const file of collectSqlFiles("supabase/migrations")) {
  const sql = fs.readFileSync(file, "utf8");
  for (const match of sql.matchAll(declaration)) declared.add((match[1] || match[2]).toLowerCase());
}

const missing = [...referenced.keys()].filter((name) => !declared.has(name.toLowerCase()));
if (missing.length) {
  console.error("Frontend RPCs missing from SQL migrations:");
  for (const name of missing.sort()) {
    console.error("- " + name + " (used by " + [...referenced.get(name)].join(", ") + ")");
  }
  process.exit(1);
}

console.log("Frontend RPC references OK: " + referenced.size + " functions are declared in SQL migrations across " + pages.length + " pages.");
