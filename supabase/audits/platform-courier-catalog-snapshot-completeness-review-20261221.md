# Platform courier catalog snapshot completeness review — 2026-12-21

Branch: `feature/maaref-commercial-platform`  
Scope: static review of the already-exported read-only catalog snapshot files in this repository. No database was queried in this step, no SQL was executed, and no production or branch schema was changed.

## Snapshot package inventory

The repository already contains two catalog-derived SQL artifacts:

1. `supabase/audits/platform-courier-live-catalog-snapshot-20261221.sql` — 18,893 bytes.
2. `supabase/audits/platform-courier-live-function-trigger-snapshot-20261221.sql` — 72,901 bytes.

A static count of their SQL statements found:

| Object group | Captured in the artifacts | Review result |
|---|---:|---|
| Core platform courier/delivery table definitions | 10 | All ten named platform tables have CREATE TABLE statements |
| Function definitions | 37 | 37 distinct function names |
| Trigger definitions | 9 | Captured trigger statements for the platform tables |
| RLS policy definitions | 7 | Partial policy coverage only |
| GRANT statements in table snapshot | 16 | Table/column grants only; not function ACL closure |
| Index statements | 6 | Index-name extraction needs manual review because the source uses conditional/index syntax |

The ten table definitions are useful current-state evidence: columns, defaults, constraints, indexes, RLS flags, selected policies and table/column grants are represented. They are not the original migration SQL or original historical ordering.

## Newly confirmed gap in the dependency closure

The function dependency manifest names 30 public relations referenced by the 37 routines. Two support relations remain without an identified CREATE TABLE source in the reviewed migration set:

- `public.courier_monitoring_events`
- `public.delivery_handoff_proofs`

They are not part of the ten-table platform core, but they are required by the captured trigger/function dependency chain. A recovery package that creates only the ten core tables would therefore still be incomplete.

The current function snapshot also does not, by itself, provide a complete replay contract for:
- exact function EXECUTE ACLs and role grants;
- all transitive helper-function definitions and overload resolution;
- every dependency relation's complete DDL;
- all policies and grants across the full 30-relation dependency set;
- extension and service prerequisites;
- original migration ordering and later replacement/rollback semantics.

## Interpretation

The catalog artifacts materially reduce uncertainty: they preserve current definitions for the ten core tables and 37 platform courier functions, plus nine trigger statements. However, reconstructing a migration from current catalog state would not restore the original migration history and would risk omitting the two unresolved support tables and other transitive dependencies.

**Decision: do not convert these snapshot SQL files into an executable bootstrap yet.** Keep them as protected audit evidence. Continue recovery for the two missing support-table creation sources and the complete ACL/dependency closure. If original source remains unavailable, prepare a separate, explicitly reviewed current-state recovery design rather than labeling it as recovered historical SQL.

## Safety boundary

No production DDL/DML, grants, policies, RPCs, or migration ledger changes. No local replay, Docker/Supabase CLI execution, paid database branch, workflow dispatch, or merge to `main`. The work remains on `feature/maaref-commercial-platform`.
