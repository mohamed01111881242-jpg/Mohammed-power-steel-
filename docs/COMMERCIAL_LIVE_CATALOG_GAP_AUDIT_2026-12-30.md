# Commercial live catalog gap audit — 2026-12-30

## Scope

Read-only SQL catalog inspection of Supabase project `al-maaref-platform` (`llkxjglbxxsrhagjfhqx`). No DDL, DML, migration, grant, secret, storage, or deployment changes were performed.

## Confirmed live findings

### 1. License issuance function is the older implementation

The live database contains one function:

`public.commercial_owner_issue_license(uuid,uuid,uuid,numeric,text,timestamptz,timestamptz,timestamptz)`

It is `SECURITY DEFINER`, denies `anon` execute, and grants `authenticated` execute. Its body begins with `private.is_platform_admin()`, so the application-level platform-owner check is present.

However, the live function body does not contain the following controls implemented by the later feature-branch candidate `20261223140000_harden_commercial_license_issuance.sql`:

- tenant row lock before issuance;
- explicit tenant status gate (pending/active only);
- pending-tenant → pending-license restriction;
- reseller/product advisory lock for quota serialization;
- `FOR SHARE` lock on the effective reseller grant;
- versioned contract snapshot and plan list-price snapshot;
- audit-log insert for license issuance.

These are direct string-presence checks against `pg_get_functiondef` of the live function, not assumptions based on migration names. This confirms that the inspected live implementation is materially older than the candidate hardening source. It does not by itself establish whether equivalent controls exist in a separate wrapper or application layer; the database function itself lacks them.

### 2. Add-on request lifecycle is absent from the live catalog

Read-only checks returned:

- `commercial.addon_requests`: absent;
- RLS state for that relation: not applicable because the relation is absent;
- public RPCs matching `commercial_%addon%`: none;
- policies for `commercial.addon_requests`: none.

The feature branch contains `20261223150000_commercial_addon_request_lifecycle.sql` and associated structural/runtime tests, but those objects are not present in the inspected live database. The add-on request/review/activation workflow is therefore not available through the inspected production database schema.

### 3. Current live inventory snapshot

- Existing license table includes `collection_mode_snapshot` and `contract_snapshot` columns.
- Their presence does not mean the live issuance function populates the later versioned snapshot fields; the function definition shows it only stores source type, collection mode, product ID and plan ID.
- The live function is owner-guarded, but that is not a substitute for the missing tenant-state, reseller quota concurrency, immutable terms and audit controls.

## Release impact

Commercial license issuance and add-on request lifecycle remain release blockers. Do not issue licenses to new tenants or activate add-on sales using assumptions that the candidate feature-branch protections are already live.

## Safe next steps

1. Preserve the live function definition and catalog evidence as a read-only baseline.
2. Establish exact source provenance and run the full candidate chain only on disposable local Supabase.
3. Review the runtime test matrices for direct/reseller tenant paths, non-owner denial, pending/active status, concurrent quota claims, immutable snapshots, audit writes, idempotency and duplicate requests.
4. Prepare a separately reviewed forward migration only after provenance and isolated replay pass. Applying it to production requires explicit approval.
5. Add the missing add-on lifecycle UI only after the backing schema/RPC candidate passes; do not expose UI controls that imply live availability.

## Safety statement

No production writes were performed. No migration was applied or repaired. No PR was merged and no deployment was triggered.
