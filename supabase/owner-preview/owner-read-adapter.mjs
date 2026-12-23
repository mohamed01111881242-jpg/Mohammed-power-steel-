/**
 * Maaref commercial owner read-only RPC adapter.
 *
 * This module deliberately does not import or initialize Supabase. Inject an
 * already-created Supabase client so credentials/configuration stay outside
 * this adapter. The client must target an isolated local/test Supabase only.
 * No writes, table queries, storage calls, or localStorage persistence exist.
 */

/** @typedef {{resellers: object[], products: object[]}} OwnerDashboard */
/** @typedef {{direct_companies: object[], reseller_companies: object[], resellers: object[], products: object[]}} OwnerDirectory */
/** @typedef {{resellers: object[], tenants: object[], policies: object[]}} OwnerAccessTargets */
/** @typedef {{invoices: object[], collection_reports: object[], settlements: object[], ledger: object[]}} OwnerFinance */
/** @typedef {{staff: object[], cases: object[], metrics: {open_cases:number, critical_cases:number, overdue_cases:number}}} OwnerSupport */

const PRODUCTION_PROJECT_REF = "llkxjglbxxsrhagjfhqx";
const RPC_NAMES = Object.freeze({
  dashboard: "commercial_owner_dashboard",
  directory: "commercial_owner_admin_directory",
  accessTargets: "commercial_owner_access_targets",
  finance: "commercial_owner_financial_dashboard",
  support: "commercial_owner_support_dashboard",
});

export class OwnerReadAdapterError extends Error {
  constructor(code, message, cause) {
    super(message);
    this.name = "OwnerReadAdapterError";
    this.code = code;
    if (cause !== undefined) this.cause = cause;
  }
}

function assertIsolatedUrl(url) {
  let parsed;
  try { parsed = new URL(url); }
  catch { throw new OwnerReadAdapterError("INVALID_URL", "A valid isolated Supabase URL is required."); }

  const host = parsed.hostname.toLowerCase();
  const local = host === "localhost" || host === "127.0.0.1" || host === "::1";
  const testDomain = host.endsWith(".test");
  const production = host === `${PRODUCTION_PROJECT_REF}.supabase.co`;
  const allowedProtocol = local ? parsed.protocol === "http:" : parsed.protocol === "https:";
  const hasEmbeddedCredentials = Boolean(parsed.username || parsed.password);
  if (production || (!local && !testDomain) || !allowedProtocol || hasEmbeddedCredentials) {
    throw new OwnerReadAdapterError(
      "NON_ISOLATED_TARGET",
      "Owner preview adapter refuses non-local targets. Use a local Supabase instance or an explicitly isolated .test endpoint."
    );
  }
}

function isRecord(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function assertArrayKeys(data, keys, rpc) {
  if (!isRecord(data) || keys.some((key) => !Array.isArray(data[key]))) {
    throw new OwnerReadAdapterError("INVALID_RESPONSE", `${rpc} returned an unexpected response envelope.`);
  }
  return data;
}

function validateResponse(kind, data, rpc) {
  const contracts = {
    dashboard: ["resellers", "products"],
    directory: ["direct_companies", "reseller_companies", "resellers", "products"],
    accessTargets: ["resellers", "tenants", "policies"],
    finance: ["invoices", "collection_reports", "settlements", "ledger"],
    support: ["staff", "cases"],
  };
  assertArrayKeys(data, contracts[kind], rpc);
  if (kind === "support") {
    const m = data.metrics;
    if (!isRecord(m) || ["open_cases", "critical_cases", "overdue_cases"].some(
      (key) => !Number.isFinite(m[key])
    )) {
      throw new OwnerReadAdapterError("INVALID_RESPONSE", `${rpc} returned invalid support metrics.`);
    }
  }
  return data;
}

/**
 * @param {{supabase: {auth:{getSession:Function},rpc:Function}, supabaseUrl:string}} options
 */
export function createOwnerReadAdapter({ supabase, supabaseUrl }) {
  if (!supabase || typeof supabase.rpc !== "function" ||
      typeof supabase.auth?.getSession !== "function") {
    throw new OwnerReadAdapterError("INVALID_CLIENT", "An authenticated Supabase client is required.");
  }
  assertIsolatedUrl(supabaseUrl);

  async function read(kind) {
    const sessionResult = await supabase.auth.getSession();
    if (sessionResult?.error) {
      throw new OwnerReadAdapterError("SESSION_ERROR", "Could not verify the current login session.", sessionResult.error);
    }
    if (!sessionResult?.data?.session?.user?.id) {
      throw new OwnerReadAdapterError("AUTH_REQUIRED", "Sign in with the isolated platform-owner test account first.");
    }

    const rpc = RPC_NAMES[kind];
    const result = await supabase.rpc(rpc);
    if (result?.error) {
      const code = result.error.code === "42501" ? "OWNER_FORBIDDEN" : "RPC_ERROR";
      throw new OwnerReadAdapterError(code, code === "OWNER_FORBIDDEN"
        ? "This account is not authorized to read owner data."
        : `Owner read request failed: ${rpc}.`, result.error);
    }
    return validateResponse(kind, result?.data, rpc);
  }

  return Object.freeze({
    dashboard: () => read("dashboard"),
    directory: () => read("directory"),
    accessTargets: () => read("accessTargets"),
    finance: () => read("finance"),
    support: () => read("support"),
  });
}

export { RPC_NAMES };
