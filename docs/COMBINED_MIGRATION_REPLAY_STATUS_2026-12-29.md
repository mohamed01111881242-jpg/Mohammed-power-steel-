# Combined migration replay — status 2026-12-29

This is a test-only evidence record for PR #84. It does not authorize production changes.

## Previous full-chain failure

- Workflow run: [52545667863](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52545667863)
- Tested head: `276316327b379d735b3d92a69f2b541e6c4acbb0`
- The full disposable migration replay applied the migration chain and passed the migration-count assertion (`233|280`), platform feature-control regression, membership-role escalation regression, support-staff permission regression, and temporary-courier permission regression.
- It then failed in `supabase/tests/unified-support-ticket-lifecycle.sql`: the earlier test expected an assigned agent to transfer a ticket. The active supervisor-controls migration correctly rejected this with SQLSTATE `42501` and message `Only a support supervisor can transfer or release cases`.

## Test correction on this branch

The lifecycle regression now detects the supervisor-only transfer policy from the installed function definition, asserts that a regular agent is denied, switches to the synthetic supervisor, and verifies that the supervisor can transfer the ticket. It also checks that the former assignee loses access, that assigned agents cannot add internal notes or change status, and that the requester sees public messages only.

The expected public-message count is derived from the actual initial public-message count, avoiding assumptions about whether a migration generation creates an opening message.

## Evidence after the correction

- The latest lifecycle-test source is in this branch at commit `28e211950d83f6b6383aaad356d99df3210c341e`.
- The isolated support department access and supervisor-control PostgreSQL job passed on this commit in run [52551120247](https://github.com/mohamed01111881242-jpg/Mohammed-power-steel-/actions/runs/52551120247).
- The browser preview, owner login-first, owner permission guard, JavaScript syntax, and Cloudflare dry-run checks also passed on this commit.
- **The full combined disposable PostgreSQL replay has not yet been demonstrated after the lifecycle-test correction.** Isolated tests do not substitute for the full-chain replay.

## Release gate

Keep PR #84 in draft/test-only state until the full combined replay passes on the corrected head. Do not merge, deploy, or apply these candidate migrations to hosted production as part of this test.
