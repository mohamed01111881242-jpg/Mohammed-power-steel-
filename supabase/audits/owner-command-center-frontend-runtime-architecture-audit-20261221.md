# Owner Command Center Frontend Runtime Architecture Audit — 2026-12-21

## Scope and safety
- Repository: `mohamed01111881242-jpg/Mohammed-power-steel-`
- Inspected ref: `feature/maaref-commercial-platform`
- Owner preview file SHA: `9946c76636421362b5c80da63677d98da9ceab74`
- Read-only inspection of repository files and workflow definitions.
- No application code, production database, secrets, or deployment settings were changed by this audit.
- No workflow was manually dispatched.

## Findings

### 1. Owner console is a single static HTML application
- Entry file: `commercial-owner-command-center-preview.html`.
- File size: 315,684 characters; 812 lines.
- The UI and its application logic are embedded in the same HTML file.
- One inline classic `<script>` block is present.
- No `type="module"`, JavaScript imports, package manifest, Vite configuration, or build step was found at the repository root under the inspected paths.
- The owner file contains no Supabase client initialization, `createClient`, Supabase reference, `.rpc()`, `fetch()`, or external API request.
- Therefore there is no existing module-loader or client-initialization seam to safely plug an imported adapter into without first changing the page architecture.

### 2. Current persistence is browser-local
The owner console stores its editable demo state in browser `localStorage`, including:
- `maaref_owner_command_center_drafts_v1`
- `maaref-owner-company-registry-v1`
- `maaref-owner-license-registry-v1`
- `maaref-owner-license-events-v1`
- `maaref-owner-finance-ledger-v1`
- `maaref-owner-finance-audit-v1`

The page itself labels its data as experimental/local. The finance and license handlers explicitly toast that changes are local only. The existing controls must not be represented as live administrative operations.

### 3. Deployment path and isolation
- The main Pages workflow deploys on pushes to `main`; it assembles the root site and an integration preview.
- The commercial preview workflow triggers on pushes to `feature/maaref-commercial-platform`.
- That workflow checks out `main`, `integration/maaref-release`, and the commercial feature branch separately, then places the feature branch under `_site/preview-commercial/`.
- It deploys a combined Pages artifact. This is a preview deployment, not proof of backend connectivity.
- The commercial preview workflow shares the Pages concurrency group name `pages` with the main Pages workflow. Any future preview push can interact with in-flight Pages deployments; check actual workflow runs after pushes and never infer success from a commit alone.
- The commercial workflow currently publishes support-console URLs, not a verified operational owner-console backend.

### 4. Existing authentication guidance
`AUTH_SETUP.md` documents email/password Supabase Auth and explicitly warns against putting secret keys in frontend code. It also says loading pages does not prove login or end-to-end workflows. This is consistent with keeping any future browser client limited to the public anon/publishable key and relying on server-side authorization/RPC guards.

## Safe implementation decision

Do not add a browser Supabase client directly to the current 315 KB owner HTML yet. The safest next implementation sequence is:

1. Create a small isolated owner-preview page or separate script asset with a documented configuration contract, leaving the existing demo page untouched.
2. Inject a Supabase client instance into a typed adapter (dependency injection); do not hardcode project secrets or a service-role key.
3. Keep the five owner RPCs read-only and make the preview explicitly refuse to call them unless a dedicated non-production Supabase URL and public anon key are provided.
4. Add mocked-client contract tests for RPC names, zero-argument calls, error propagation, and response-shape validation. These tests can run without a database.
5. Only after the isolated migration baseline is replayable, perform authenticated runtime tests with synthetic accounts and the non-production environment.
6. Do not wire any mutation RPC or enable create/update/delete actions until RLS/authorization and isolated runtime tests pass.

## Blockers that remain
- The local migration replay baseline is still incomplete; missing authoritative historical DDL and duplicate migration versions remain blockers.
- The owner page has no modular frontend build/runtime architecture.
- No isolated Supabase test project/database has been demonstrated as available and replayable.
- No live owner RPC call, authenticated identity test, or browser integration test was performed in this audit.

## Conclusion
The immediate frontend blocker is not a missing Supabase URL alone: the owner console is a self-contained local-only HTML application without a module seam. The next safe coding step is to build an isolated, non-production adapter harness and mocked tests, not to connect the existing owner page to production.
