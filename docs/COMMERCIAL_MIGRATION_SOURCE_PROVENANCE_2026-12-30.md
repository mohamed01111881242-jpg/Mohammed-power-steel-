# Commercial migration source provenance — 2026-12-30

## Scope and method

Read-only reconciliation of hosted Supabase migration ledger against `feature/maaref-commercial-platform`.

- Supabase project: `al-maaref-platform`, ref `llkxjglbxxsrhagjfhqx`.
- Release candidate PR #124 head inspected: `dc7c99692d5d336dbf894c05ef287838943edd1a`.
- Source branch: `feature/maaref-commercial-platform`.
- Hosted migration ledger contains **33** rows whose names include `commercial`.
- The feature branch contains **39** commercial-named SQL files.
- All 33 hosted rows have exactly one source file whose normalized migration name matches the ledger name.
- Hosted ledger versions use `2026121919...`; source filenames use earlier `20261217...` and `20261218...` prefixes. Mapping below is by normalized name, not timestamp.
- Git blob SHA is the identifier of the current source file. **Supabase does not store a SQL source digest in its migration ledger, so this SHA does not prove byte-for-byte identity with the SQL historically executed in production.**
- No production SQL, migration ledger, schema, data, storage object, or deployment target was changed during this audit.

## One-to-one name mapping

| Hosted version | Hosted ledger name | Feature-branch SQL source | Git blob SHA |
|---|---|---|---|
| 20261219194850 | `commercial_catalog_licensing_foundation` | `20261217180000_commercial_catalog_licensing_foundation.sql` | `93639758a2e9dcdd81e92c68692690ab6f817a19` |
| 20261219194856 | `commercial_initial_catalog_entries` | `20261217190000_commercial_initial_catalog_entries.sql` | `aa4bbe6b32c5ee4f460a9e3e2fa1b78f32d15a70` |
| 20261219194901 | `commercial_tenant_memberships` | `20261217200000_commercial_tenant_memberships.sql` | `93876db70c1d73e3cb6425357994080dc8564456` |
| 20261219194904 | `commercial_owner_control_rpcs` | `20261217210000_commercial_owner_control_rpcs.sql` | `d2c2addf93e0dfe1391418fbb992aa98376b657f` |
| 20261219194906 | `commercial_reseller_operations` | `20261217220000_commercial_reseller_operations.sql` | `80d8446c9e726b5a2f5c8109c6e2a784e668e6a7` |
| 20261219194908 | `commercial_tenant_invitation_acceptance` | `20261217230000_commercial_tenant_invitation_acceptance.sql` | `32e3b521c116ead410b66468dcde265aaa8169ae` |
| 20261219194911 | `commercial_portal_rpcs` | `20261217240000_commercial_portal_rpcs.sql` | `05fdf47f05ff1a275e6230da9f56b37c690ee89a` |
| 20261219194913 | `commercial_owner_catalog_controls` | `20261217250000_commercial_owner_catalog_controls.sql` | `22be41877c40c041378ccb818d1da846cf854032` |
| 20261219194916 | `commercial_reseller_grant_revocation` | `20261217250100_commercial_reseller_grant_revocation.sql` | `e6935beb49cb2ac77e169a75239d2fb080bc1e72` |
| 20261219194936 | `commercial_financial_ledger_and_settlements` | `20261217260000_commercial_financial_ledger_and_settlements.sql` | `9d3694faaf229fa50d486e51f645b446429213b9` |
| 20261219194941 | `commercial_finance_history_and_dashboards` | `20261217270000_commercial_finance_history_and_dashboards.sql` | `400771f2fb544026139ebb0b5ed3c4d07386655f` |
| 20261219194943 | `commercial_owner_admin_directory` | `20261217280000_commercial_owner_admin_directory.sql` | `fc759f22b8d42ec14fa9491effe15947ed96b654` |
| 20261219194945 | `commercial_owner_company_management` | `20261217290000_commercial_owner_company_management.sql` | `b93bb178f3f3540b26d40a58d70b9181a01180e0` |
| 20261219194947 | `commercial_owner_catalog_management` | `20261217300000_commercial_owner_catalog_management.sql` | `4d29842ebb3858dc272b9681b37074fa80537f38` |
| 20261219194949 | `commercial_owner_license_management` | `20261217310000_commercial_owner_license_management.sql` | `8d12167f68c0c5d459174c90adfcb2b207ba5263` |
| 20261219194951 | `commercial_reseller_permissions_and_audit` | `20261217320000_commercial_reseller_permissions_and_audit.sql` | `09d8b0e80d01f2e1e675cc390397e860c0e7293b` |
| 20261219194954 | `commercial_owner_access_policies` | `20261217330000_commercial_owner_access_policies.sql` | `ca79b434c2d296e3ae16aeebf29587d3142937b4` |
| 20261219194958 | `commercial_tenant_team_permissions` | `20261217340000_commercial_tenant_team_permissions.sql` | `c2663c5518fa76f1dd5dd74ffec0c50633b2f3d9` |
| 20261219195005 | `commercial_invoice_billing_periods` | `20261217350000_commercial_invoice_billing_periods.sql` | `8b791ca3ff880c0d872f556d362a1bc2f8be6306` |
| 20261219195009 | `commercial_tenant_branding_and_dashboard` | `20261217360000_commercial_tenant_branding_and_dashboard.sql` | `e615ad3e699bdc9ee1f5dab49bab5f246ea7a100` |
| 20261219195011 | `commercial_tenant_operating_units` | `20261217370000_commercial_tenant_operating_units.sql` | `c08a54048624caafcf3050c112deb2362dae3225` |
| 20261219195013 | `commercial_plan_entitlement_controls` | `20261217380000_commercial_plan_entitlement_controls.sql` | `3fca7a36209a6685d4bbf52afd05389965d94f5b` |
| 20261219195015 | `commercial_tenant_delivery_workspace` | `20261217380100_commercial_tenant_delivery_workspace.sql` | `7e7503aa97e4f567feaa0e69a23dae5ba0d8ba72` |
| 20261219195018 | `commercial_tenant_restaurant_branches` | `20261217400000_commercial_tenant_restaurant_branches.sql` | `067ecbbe7679dc48fc89b5b0b110c740123d00c2` |
| 20261219195020 | `commercial_public_tenant_storefront` | `20261217400100_commercial_public_tenant_storefront.sql` | `cad29bb018d9ee950ba8afdb34cc08f55a9bd6a1` |
| 20261219195107 | `commercial_company_support_desk` | `20261218100000_commercial_company_support_desk.sql` | `82adb47d9512462c06661106b138f127d43ecac2` |
| 20261219195112 | `commercial_support_notifications_and_company_cases` | `20261218110000_commercial_support_notifications_and_company_cases.sql` | `2d550989c64837f27f95d911b3fee9daf625c320` |
| 20261219195115 | `commercial_support_permission_hardening` | `20261218120000_commercial_support_permission_hardening.sql` | `e9db1ea99961e918ae54ab66050634f19eda073f` |
| 20261219195117 | `fix_commercial_support_scoped_staff_lookup` | `20261218130000_fix_commercial_support_scoped_staff_lookup.sql` | `2eee0f0e837abef8be9c67824d358ac42614755e` |
| 20261219195120 | `commercial_support_company_target_directory` | `20261218140000_commercial_support_company_target_directory.sql` | `e30c5ab0e3e696e74b99198043df56e34ed9d56b` |
| 20261219195122 | `commercial_support_critical_owner_alerts` | `20261218150000_commercial_support_critical_owner_alerts.sql` | `30302768a24d6ae1ca435e7240c1ae344017dbd8` |
| 20261219195125 | `commercial_support_assist_and_unassigned_alerts` | `20261218160000_commercial_support_assist_and_unassigned_alerts.sql` | `70c69035546558a049dd88821509923d22609378` |
| 20261219195128 | `commercial_support_l2_scope_and_team_privacy` | `20261218170000_commercial_support_l2_scope_and_team_privacy.sql` | `3a0b32100e75f3234f44e8875ffa42c22a77d56b` |

## Six additional commercial source migrations on the feature branch

These files are not among the 33 hosted commercial ledger rows. Their current source contents and corresponding live catalog objects were inspected read-only.

| Source file | Live catalog evidence | Assessment |
|---|---|---|
| `20261221140000_commercial_owner_audit_corrections.sql` | `commercial.capture_financial_audit_event()` and the three named invoice/collection/settlement audit triggers were not found. | Not evidenced as applied. |
| `20261222100000_commercial_owner_restaurant_delivery_capabilities.sql` | Live `public.commercial_owner_set_access_policy(text,uuid,text,boolean)` contains the restaurant and delivery capability keys and validation logic present in this source. | Effect appears present; ledger attribution and byte identity are unproven. |
| `20261223100000_commercial_owner_direct_tenant_contact_email.sql` | Only the legacy three-argument owner-create function exists. The four-argument owner/contact-email signature is absent; live function still uses owner email as contact email. | Not applied in the inspected form. |
| `20261223120000_commercial_public_menu_unit_visibility_fix.sql` | Live `commercial_tenant_create_branch`, `commercial_tenant_set_publication`, and `commercial_public_tenant_storefront` still contain the older `account_type='restaurant'` and/or `is_listed=true` checks targeted by the patch. | Not applied in the inspected form. |
| `20261223140000_harden_commercial_license_issuance.sql` | Live license issuance function lacks the pending-tenant status gate, reseller quota serialization, and versioned contract snapshot found in this source. | Not applied in the inspected form; commercial authorization/contract integrity gap. |
| `20261223150000_commercial_addon_request_lifecycle.sql` | `commercial.addon_requests` and the add-on request RPCs were not found in the live catalog. | Not applied; add-on request lifecycle is unavailable in the inspected live DB. |

## Release implications

1. The 33 original commercial SQL sources are **located** on `feature/maaref-commercial-platform`; the earlier statement that they were absent from the repository altogether was too broad.
2. They are not present on the clean release candidate under the hosted ledger's version prefixes. Do not copy or rename them into the release migration directory blindly.
3. The six later feature-branch migrations require individual promotion decisions. Live catalog evidence indicates five are not present in the inspected form; one permission-catalog effect appears present.
4. Before release, recover original commit/PR provenance for the 33 source files and compare complete live function/table/policy definitions against the candidates. Then run a fresh disposable replay using the exact candidate source chain and commercial RLS/RPC/tenant-isolation tests.
5. Do not mark versions applied, rewrite hosted migration history, run migration repair, apply migrations, or deploy as part of this reconciliation.

## Evidence limitations

- This pass proves a one-to-one **name mapping**, not exact historical SQL byte identity.
- Catalog checks are point-in-time reads. An absent object name/signature does not rule out equivalent behavior implemented under another name.
- No real customer, provider, courier, support, or tenant workflow was exercised by this provenance audit.

## Status

- 33/33 hosted commercial ledger entries have one same-name SQL candidate on the feature branch.
- 0/33 candidate files have been copied, renamed, or replayed in this audit.
- Six later migrations are separately classified above.
- No production database, records, secrets, or deployment targets were changed.
- PR #124 remains draft and unmerged.


## Commit-history and CI follow-up (read-only)

The feature branch head inspected for this follow-up is `f903210f21431662fb74ec327c51025cb52bfef6`.

Representative Git history checks show why filename matching cannot be treated as proof of production provenance:

- Foundation file `20261217180000_commercial_catalog_licensing_foundation.sql` is present at commit `aeaa423f5511efe4c3bf90016f7b7e6b7dc9d486` (2026-12-17 19:43:24Z) with blob `93639758a2e9dcdd81e92c68692690ab6f817a19`. The current feature branch copy has the same blob SHA, so this sampled file has not changed since that commit.
- Support desk file `20261218100000_commercial_company_support_desk.sql` has a pre-fix blob `cf775689e9ba34c805172d3473dac1651cbb3ae9` at parent commit `ff945c656be37ac6bcab5328998057de120cf6b7`. A later commit `9cfa09d8d845c9a088dc9c6e61900594e518f926` (2026-12-19 19:52:40Z) changed the file to blob `82adb47d9512462c06661106b138f127d43ecac2` to fix SQL dollar quoting. The corresponding hosted ledger version is `20261219195107`, earlier than that fix commit timestamp. This is a concrete chronology mismatch: the current corrected source cannot be assumed to be the exact bytes executed for that ledger row.
- A later repository tree-preservation commit on 2026-12-23 retained the current feature tree; this does not itself prove production applied the later file bytes.

CI follow-up on feature branch head `f903210f21431662fb74ec327c51025cb52bfef6` found one push-triggered run, `Deploy isolated Maaref commercial support preview` (run 51560232974, success). This is a preview deployment, not a commercial migration/runtime test. No push-triggered run for `Isolated commercial branch and license hardening` was returned for that head. The workflow definition exists and would run on a matching push or manual dispatch, but the available GitHub connector does not expose a workflow-dispatch action in this session. Therefore the runtime tests found in the feature branch have **not been proven to have run successfully on this exact feature head**.

## Updated decision

- Name mapping: complete for 33/33.
- Exact historical SQL provenance: **not proven**; at least the sampled support desk file has a post-ledger correction.
- Commercial runtime test coverage: test files and workflow definitions exist, but no successful exact-head run for the commercial branch/license hardening workflow is evidenced here.
- The release branch remains blocked. Do not copy, rename, or replay the current feature source set into the release branch until the original production-applied SQL bytes or an authorized canonical source are established and the exact candidate passes isolated replay.


## Workflow migration-coverage audit (additional blocker)

The feature branch workflow `.github/workflows/test-commercial-branch-license-hardening.yml` was inspected directly (blob `1db48659df599c201f98c3bc5582f7512b317233`). Its migration loop applies only `20261217*.sql` and `20261223*.sql` (with one explicitly skipped notification file). It does **not** apply the commercial support migrations dated `20261218*.sql`, nor the later commercial deltas dated `20261221*.sql` and `20261222*.sql`.

The feature branch currently contains 39 commercial-named migration files:
- 25 files dated 2026-12-17,
- 7 files dated 2026-12-18,
- 1 file dated 2026-12-21,
- 1 file dated 2026-12-22,
- 4 files dated 2026-12-23,
- 1 additional 2026-12-17 timestamped storefront file included in the 25 count.

Therefore, even if the isolated commercial workflow passes, its current migration loop is not a complete replay of the 39-file commercial source set. In particular, the seven support-desk migrations are absent from that loop. The workflow also uses a hand-selected baseline and does not establish a verified byte-for-byte production history. Treat its scope as a focused branch/license test slice, not full commercial-chain acceptance.

The safe remediation is to build a separate candidate workflow that explicitly enumerates the approved commercial migration set in dependency order, includes all seven support migrations and the two intermediate commercial deltas where appropriate, and fails closed if any expected file is missing. It must run only against disposable local Supabase. Do not silently broaden the existing feature workflow or run this candidate against production.


## Commit-time blob provenance follow-up (2026-12-30)

A read-only Git history comparison was completed for all 33 hosted commercial ledger rows. For each source file, the last Git commit at or before the hosted migration version timestamp was identified, and the file blob at that commit was compared with the current feature-branch blob.

- **28/33** current source blobs match the blob at the last pre-ledger commit.
- **5/33** differ because the source file was changed after the corresponding hosted ledger version timestamp.
- This is stronger than filename matching, but it is still not proof that the exact Git blob was the SQL payload sent to Supabase. The migration ledger stores no source digest and the original deployment artifact has not been recovered.

| Hosted version | Source file | Blob at last commit no later than ledger version | Current source blob | Later source change |
|---|---|---|---|---|
| 20261219194936 | `20261217260000_commercial_financial_ledger_and_settlements.sql` | `aa065a6d4c8ea8c929188125b899917cdd9d79c4` | `9d3694faaf229fa50d486e51f645b446429213b9` | `75a00009c753ef0ec492acccbc49bb851f851837`, 2026-12-19 19:52:35Z |
| 20261219195005 | `20261217350000_commercial_invoice_billing_periods.sql` | `15af7ec92c28f1c656f55412fc2f7ef58b0bd295` | `8b791ca3ff880c0d872f556d362a1bc2f8be6306` | `ff945c656be37ac6bcab5328998057de120cf6b7`, 2026-12-19 19:52:38Z |
| 20261219195011 | `20261217370000_commercial_tenant_operating_units.sql` | `cfdebb6f585a66355bbb5f120482afa88baaaae3` | `c08a54048624caafcf3050c112deb2362dae3225` | `6ed871a1475503a3b78d87814a215d74ccd7eefa`, 2026-12-22 22:47:09Z |
| 20261219195018 | `20261217400000_commercial_tenant_restaurant_branches.sql` | `c089bc9a9619ba64b51d0726ba0fd01ddb610c01` | `067ecbbe7679dc48fc89b5b0b110c740123d00c2` | `040fa0b4b8f59cabafcbb131c9549181ada89213`, 2026-12-22 22:06:26Z |
| 20261219195107 | `20261218100000_commercial_company_support_desk.sql` | `cf775689e9ba34c805172d3473dac1651cbb3ae9` | `82adb47d9512462c06661106b138f127d43ecac2` | `9cfa09d8d845c9a088dc9c6e61900594e518f926`, 2026-12-19 19:52:40Z |

The other 28 rows had current blob SHA equal to the blob retrieved at the last pre-ledger commit. Their individual mappings remain in the table above.

### Implications

1. Preserve the five pre-ledger blobs as historical candidates; do not overwrite current source files or retimestamp migrations.
2. The full current-source commercial replay passed in disposable Supabase CI run `52841706503`; it applied 42 dated migration files across the selected source slices and passed the branch, license issuance and add-on request runtime matrices.
3. A broader structural suite then exposed an ACL gap: `commercial_owner_issue_invoice(uuid,numeric,timestamptz)` lacked authenticated execute in the disposable replay and also lacks it in the read-only live catalog. A candidate follow-up grant migration was added on the feature branch as `20261223160000_restore_commercial_invoice_owner_rpc_grant.sql`; its validation is pending in run `52842493897`.
4. The five historical blobs have not yet been replayed as a historical snapshot. The current-source replay success must not be described as proof of byte-for-byte historical provenance.
