import test from "node:test";
import assert from "node:assert/strict";
import { createOwnerReadAdapter, OwnerReadAdapterError, RPC_NAMES } from "./owner-read-adapter.mjs";

const fixtures = {
  dashboard: { resellers: [], products: [] },
  directory: { direct_companies: [], reseller_companies: [], resellers: [], products: [] },
  accessTargets: { resellers: [], tenants: [], policies: [] },
  finance: { invoices: [], collection_reports: [], settlements: [], ledger: [] },
  support: { staff: [], cases: [], metrics: { open_cases: 0, critical_cases: 0, overdue_cases: 0 } },
};

function makeClient({ session = true, rpcError = null, dataByRpc = fixtures } = {}) {
  const calls = [];
  return {
    calls,
    client: {
      auth: { getSession: async () => ({ data: { session: session ? { user: { id: "synthetic-owner" } } : null }, error: null }) },
      rpc: async (name) => {
        calls.push(name);
        return { data: dataByRpc[Object.keys(RPC_NAMES).find((k) => RPC_NAMES[k] === name)] ?? null, error: rpcError };
      },
    },
  };
}

test("rejects a production or public Supabase endpoint before any call", () => {
  const { client } = makeClient();
  assert.throws(() => createOwnerReadAdapter({ supabase: client, supabaseUrl: "https://llkxjglbxxsrhagjfhqx.supabase.co" }),
    (e) => e instanceof OwnerReadAdapterError && e.code === "NON_ISOLATED_TARGET");
  assert.throws(() => createOwnerReadAdapter({ supabase: client, supabaseUrl: "https://example.com" }),
    (e) => e.code === "NON_ISOLATED_TARGET");
  assert.throws(() => createOwnerReadAdapter({ supabase: client, supabaseUrl: "ftp://localhost:54321" }),
    (e) => e.code === "NON_ISOLATED_TARGET");
  assert.throws(() => createOwnerReadAdapter({ supabase: client, supabaseUrl: "https://user:secret@localhost:54321" }),
    (e) => e.code === "NON_ISOLATED_TARGET");
});

test("requires an authenticated session before invoking any RPC", async () => {
  const { client, calls } = makeClient({ session: false });
  const api = createOwnerReadAdapter({ supabase: client, supabaseUrl: "http://127.0.0.1:54321" });
  await assert.rejects(api.dashboard(), (e) => e.code === "AUTH_REQUIRED");
  assert.deepEqual(calls, []);
});

test("calls the five exact public RPCs with no arguments and validates envelopes", async () => {
  const { client, calls } = makeClient();
  const api = createOwnerReadAdapter({ supabase: client, supabaseUrl: "http://127.0.0.1:54321" });
  assert.deepEqual(await api.dashboard(), fixtures.dashboard);
  assert.deepEqual(await api.directory(), fixtures.directory);
  assert.deepEqual(await api.accessTargets(), fixtures.accessTargets);
  assert.deepEqual(await api.finance(), fixtures.finance);
  assert.deepEqual(await api.support(), fixtures.support);
  assert.deepEqual(calls, Object.values(RPC_NAMES));
});

test("maps SQLSTATE 42501 to an explicit owner-forbidden error", async () => {
  const { client } = makeClient({ rpcError: { code: "42501", message: "permission denied" } });
  const api = createOwnerReadAdapter({ supabase: client, supabaseUrl: "http://localhost:54321" });
  await assert.rejects(api.dashboard(), (e) => e.code === "OWNER_FORBIDDEN");
});

test("propagates non-authorization RPC failures without demo fallback", async () => {
  const { client } = makeClient({ rpcError: { code: "PGRST000", message: "network failure" } });
  const api = createOwnerReadAdapter({ supabase: client, supabaseUrl: "http://localhost:54321" });
  await assert.rejects(api.finance(), (e) => e.code === "RPC_ERROR");
});

test("rejects malformed envelopes and malformed support metrics", async () => {
  const malformed = { ...fixtures, support: { staff: [], cases: [], metrics: { open_cases: "0", critical_cases: 0, overdue_cases: 0 } } };
  const { client } = makeClient({ dataByRpc: malformed });
  const api = createOwnerReadAdapter({ supabase: client, supabaseUrl: "http://localhost:54321" });
  await assert.rejects(api.support(), (e) => e.code === "INVALID_RESPONSE");
});

test("does not call table CRUD, mutation RPCs, or browser storage", async () => {
  const { client, calls } = makeClient();
  const api = createOwnerReadAdapter({ supabase: client, supabaseUrl: "http://localhost:54321" });
  await api.dashboard();
  assert.deepEqual(calls, [RPC_NAMES.dashboard]);
  assert.equal(Object.keys(api).some((key) => /create|update|delete|issue|set/i.test(key)), false);
});
