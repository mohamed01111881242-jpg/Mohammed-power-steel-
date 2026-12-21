# Browser preview connection — safe handoff

## Current state

The preview contains a read-only UI bridge and a five-RPC adapter. The bridge accepts an already-created Supabase client through the in-memory global `window.MAAREF_OWNER_TEST_RUNTIME`, or through `window.maarefConnectOwnerReadUi({ supabase, supabaseUrl })`.

The adapter requires an authenticated session and rejects the production project URL, non-local public hosts, insecure local schemes, and URL-embedded credentials.

## What is verified

- The adapter's mocked tests pass.
- The bridge's mocked DOM tests pass.
- The focused owner-read dependency replay passed against disposable local Supabase.
- All five RPCs denied anonymous and authenticated non-owner identities and succeeded for a synthetic local platform owner.

## What is not yet connected

The public GitHub Pages preview is a static browser page. The disposable Supabase instance used by CI is stopped at the end of the workflow and is not reachable from the public preview. Therefore the preview correctly remains offline until a separate isolated test Supabase project is provided.

## Required before browser connection

1. Create or designate a separate non-production Supabase project for owner-preview testing. Do not use the production project.
2. Apply only the reviewed owner-read dependency closure to that isolated project, after reviewing any platform-specific baseline needs.
3. Create a synthetic test owner and a non-owner test identity. Do not copy production users or rows.
4. Provide the isolated project URL and anon key to the browser runtime only; never commit them to Git, HTML, a URL, or localStorage.
5. Authenticate the synthetic owner in the isolated test project and pass the resulting Supabase client and isolated URL to the bridge in memory.
6. Test all five read buttons in a real browser, then separately test non-owner denial.
7. Remove or rotate temporary test credentials after validation.

## Cost and safety gate

No new hosted project was created and no paid service was enabled. Do not provision a paid resource or make a production change without explicit approval of the exact cost and action.

## Integration contract

The bridge's current in-memory entry points are:

- Set `window.MAAREF_OWNER_TEST_RUNTIME = { supabase, supabaseUrl }` before the module initializes; or
- Call `window.maarefConnectOwnerReadUi({ supabase, supabaseUrl })` after the module loads.

The `supabase` value must be a Supabase JS client already authenticated as the synthetic test owner. The bridge exposes read-only RPC calls only. It does not accept or store passwords, service-role keys, or session tokens itself.

## Explicit limitations

A successful CI local-runtime test is not the same as a browser test. Until a separate isolated hosted test project and synthetic browser session exist, the preview remains disconnected. No live production connectivity, writes, licensing actions, invoicing, collections, or support mutations are enabled by this bridge.


## Isolated owner write workbench

`owner-write-ui-bridge.mjs` adds a deliberately limited owner write workbench to the actual owner command-center page only when all of these are true:

- The runtime explicitly sets `isIsolatedTestRuntime: true`.
- The Supabase URL is exactly local HTTP on `localhost:54321` or `127.0.0.1:54321`.
- An authenticated Supabase client is injected.

The workbench exposes five allowlisted operations in isolated mode: product lifecycle updates, product-plan creation, direct-company onboarding for an already registered owner email, tenant status changes, and tenant/reseller access-policy changes. The original two product operations have full Chromium browser integration coverage (including audit and non-owner denial). The three company/access controls have been added to the isolated UI but still require dedicated browser runtime assertions before they can be treated as verified. The bridge calls guarded owner RPCs only; it does not write tables directly, persist secrets, or use a service-role key. Do not expose any of these write controls in the public preview or production.

This is an isolated test workbench, not production CRUD approval. The regular public preview remains offline/local-demo unless a separately approved isolated backend is configured. No production URL or credentials are supported by this bridge.
