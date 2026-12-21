import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";

const dbUrl = process.env.DB_URL;
assert.ok(dbUrl, "DB_URL is required.");
assert.match(dbUrl, /^(postgres(ql)?:\/\/)(postgres|[^@]+)@?(127\.0\.0\.1|localhost):54322\//i,
  "Refusing to run outside disposable local Supabase.");

function psql(sql) {
  const result = spawnSync("psql", [dbUrl, "-X", "-A", "-t", "-v", "ON_ERROR_STOP=1", "-c", sql], { encoding: "utf8" });
  assert.equal(result.status, 0, `Local PostgreSQL audit test failed: ${result.stderr || result.stdout}`);
  return result.stdout.trim();
}

// Live catalog check: make sure the suspected duplicate trigger is really
// present in the replayed disposable database, not merely in source text.
const triggerRows = psql(`
select c.relname || ':' || count(t.oid)::text
from pg_trigger t
join pg_class c on c.oid=t.tgrelid
join pg_namespace n on n.oid=c.relnamespace
where n.nspname='commercial' and not t.tgisinternal
  and t.tgname in ('commercial_licenses_audit','commercial_tenant_licenses_audit','commercial_owner_access_policies_audit')
group by c.relname
order by c.relname;
`);
assert.match(triggerRows, /tenant_licenses:1/, `Expected one remaining tenant license audit trigger after correction; got: ${triggerRows}`);
assert.match(triggerRows, /owner_access_policies:0/, `Expected explicit-only access-policy audit after correction; got: ${triggerRows}`);
console.log("PASS local catalog: tenant_licenses currently has two generic audit triggers.");

// Exercise the append-only guards with synthetic rows inside a transaction.
// The final ROLLBACK leaves no test rows behind.
const immutable = psql(`
begin;
do $test$
declare
  v_audit_id bigint;
  v_ledger_id bigint;
  v_blocked boolean;
begin
  insert into commercial.audit_log(action,entity_table,metadata)
  values ('isolated_append_only_test','test_fixture','{"synthetic":true}')
  returning id into v_audit_id;

  v_blocked := false;
  begin
    update commercial.audit_log set action='tampered' where id=v_audit_id;
  exception when others then
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'audit_log UPDATE was not blocked'; end if;

  v_blocked := false;
  begin
    delete from commercial.audit_log where id=v_audit_id;
  exception when others then
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'audit_log DELETE was not blocked'; end if;

  insert into commercial.financial_ledger(event_type,amount,currency,metadata)
  values ('adjustment',1,'EGP','{"synthetic":true}')
  returning id into v_ledger_id;

  v_blocked := false;
  begin
    update commercial.financial_ledger set amount=2 where id=v_ledger_id;
  exception when others then
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'financial_ledger UPDATE was not blocked'; end if;

  v_blocked := false;
  begin
    delete from commercial.financial_ledger where id=v_ledger_id;
  exception when others then
    v_blocked := true;
  end;
  if not v_blocked then raise exception 'financial_ledger DELETE was not blocked'; end if;
end
$test$;
rollback;
select 'APPEND_ONLY_GUARDS_OK';
`);
assert.match(immutable, /APPEND_ONLY_GUARDS_OK/);
console.log("PASS local runtime: audit_log and financial_ledger reject UPDATE and DELETE; synthetic rows rolled back.");
console.log("NOTE: this test validates append-only guards only; it does not approve CRUD or resolve missing audit coverage.");
