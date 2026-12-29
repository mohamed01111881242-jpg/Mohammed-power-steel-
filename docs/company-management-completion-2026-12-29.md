# Company Management Completion — 2026-12-29

## Working branch
`work/company-management-completion-2026-12-29`, based on `feature/maaref-commercial-platform`.
This is intentionally isolated. Do not merge to `main` or deploy migrations from this branch without separate review and explicit approval.

## Changes in this work batch
- Fixed a browser-global shadowing defect in `company.js`: the Supabase URL constant previously used the identifier `URL`, which masked the browser's built-in `URL` constructor. The logo preview's `URL.createObjectURL(file)` could therefore fail. The constant is now `SUPABASE_URL`.
- Added a tenant deep-link contract: `company.html?tenant_id=<id>` selects the requested active company only when the signed-in user has an active owner/admin membership. Unknown, inactive, or unauthorized tenant IDs are rejected with a clear message; no client-supplied ID grants access.
- Added a scoped company-portal link to each active company card in `commercial-companies.html`.
- Added `.github/workflows/validate-company-management.yml` for syntax and focused contract checks.

## Existing server-backed company functions found on the commercial branch
- Owner-only direct company creation: `commercial_owner_create_direct_tenant_for_email`.
- Company directory and owner catalog reads: `commercial_owner_admin_directory`, `commercial_owner_dashboard`.
- Tenant portal reads: `commercial_tenant_my_companies`, `commercial_tenant_dashboard`.
- Branding update, publication gate, operating-unit creation, restaurant branch dashboard/creation, team dashboard, invitations, membership updates, and invite acceptance are wired to named RPCs in the branch's frontends.

## Blocking gaps before claiming full company onboarding is complete
1. The old `commercial-tenant-control-preview.html` wizard is explicitly local-only and saves its company setup in browser `localStorage`; it does not create a server-backed company, license, feature entitlements, roles, or branches.
2. The server-backed owner creation RPC currently accepts only company display name, registered owner email, and optional phone. It creates a pending tenant and owner membership; it does not persist activity/subtype, initial branch, requested features, service pages, role matrix, brand/domain, or operating-unit configuration.
3. The approved onboarding storage design in `docs/company-onboarding-secure-storage.md` describes a separate request table and owner-only RPCs, but the document explicitly states that the migration/RPCs are not implemented.
4. The company portal currently creates only restaurant and delivery-company operating units. Other verticals (sports, salon, medical, property, hotels, venues, rentals, transport, education, field services, etc.) need validated provisioning contracts before showing live creation controls.
5. Production migration provenance remains a release blocker. The branch's own read-only audit reports that the commercial foundation migration versions were not recorded as applied in the production migration ledger. The repository history is not a complete production replay source. Do not run migrations against production or infer production readiness from these files.

## Validation status
- GitHub commits were created on this isolated branch.
- The focused GitHub Actions workflow file was added, but no workflow run was returned for the latest commit at the time of this report. Therefore syntax/CI success is **not yet verified**.
- No production database writes, migrations, PR creation, merge, or deployment were performed.

## Follow-up work completed
- The company dashboard now carries the selected `tenant_id` into the team and support portals.
- Team management now validates the requested company against the signed-in user's active owner/admin memberships before selecting it; unauthorized or unavailable IDs are rejected.
- The support portal filters its target list to the requested company and rejects a company outside the user's authorized support targets.
- The team portal's return link preserves the selected company context.
- The old local-only company setup preview now prominently links to the actual owner company-creation screen and labels its save action as a local preview only, to avoid implying that it creates a real tenant.
- CI runs #4 and the subsequent team-portal changes completed successfully for JavaScript syntax and the selected-company navigation contract. The later legacy-preview workflow extension has not yet produced a run.

## Remaining verified limitations
- The onboarding request table and save-draft RPC from the approved design still do not exist in the repository migrations. No request draft can be safely persisted yet.
- The real owner creation RPC still creates only a pending direct tenant and active owner membership from display name, registered owner email, and optional phone.
- The company portal's live operating-unit creation remains limited to restaurant and delivery-company types. The other business activities need real catalog and provisioning RPCs before they can be presented as operational.
- Browser end-to-end testing, real account testing, RLS tenant-isolation testing, isolated PostgreSQL migration replay, and production migration provenance are still outstanding.

- Invitation acceptance now opens the selected company's team portal using its `tenant_id`.
- CI exposed a pre-existing syntax error in the local-only company wizard: two literal escaped newline sequences had been inserted into the JavaScript object catalog. They were replaced with actual line breaks.
- The corrected wizard passed the full company-management validation workflow on commit `aafea062acfc070d69787126b2ce9fbd2fe47452` (GitHub Actions run #9, success).
