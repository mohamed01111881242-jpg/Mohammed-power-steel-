import { connectOwnerReadUi } from "/supabase/owner-preview/owner-read-ui-bridge.mjs";
import { connectOwnerWriteUi } from "/supabase/owner-preview/owner-write-ui-bridge.mjs";

const configResponse = await fetch("/__test/runtime");
if (!configResponse.ok) throw new Error("Local browser test runtime config unavailable");
const config = await configResponse.json();

const supabase = {
  auth: {
    async getSession() {
      return { data: { session: { user: { id: config.userId } } }, error: null };
    },
  },
  async rpc(name, args = {}) {
    const response = await fetch(`${config.apiUrl}/rest/v1/rpc/${name}`, {
      method: "POST",
      headers: {
        apikey: config.anonKey,
        Authorization: `Bearer ${config.accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(args),
    });
    const data = await response.json().catch(() => null);
    return response.ok
      ? { data, error: null }
      : { data: null, error: { code: data?.code, message: data?.message || response.statusText } };
  },
};

window.MAAREF_OWNER_TEST_RUNTIME = { supabase, supabaseUrl: config.apiUrl, isIsolatedTestRuntime: config.isIsolatedTestRuntime === true };
connectOwnerReadUi(window.MAAREF_OWNER_TEST_RUNTIME);
if (config.isIsolatedTestRuntime === true && document.getElementById("page-home")) {
  connectOwnerWriteUi(window.MAAREF_OWNER_TEST_RUNTIME);
}
