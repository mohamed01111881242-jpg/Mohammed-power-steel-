# Owner read RPC runtime verification — 2026-12-21

## Result

The focused owner-read dependency replay and real-identity smoke test completed successfully in GitHub Actions.

- Workflow run: 50795749823
- Workflow: Isolated owner read RPC runtime checks
- Tested commit: 86f0be569ba41a67c03a207f324fa974ba047291
- Job: Replay owner-only dependency slice and test real local identities
- Job ID: 156757103323
- Conclusion: success

## What ran

1. Started a disposable local Supabase stack in the GitHub Actions runner.
2. Replayed the focused owner-read dependency closure from checked-in SQL sources, using a deliberate ordering adjustment for the invoice billing-period columns required by the finance dashboard RPC.
3. Created synthetic local auth identities: anonymous, authenticated non-owner, and synthetic platform owner.
4. Called each of the five owner read RPCs through the local API.
5. Stopped the disposable local Supabase stack.

## Runtime results

| RPC | Anonymous | Authenticated non-owner | Synthetic owner |
|---|---|---|---|
| commercial_owner_dashboard | denied | denied (42501) | read succeeded |
| commercial_owner_admin_directory | denied | denied (42501) | read succeeded |
| commercial_owner_access_targets | denied | denied (42501) | read succeeded |
| commercial_owner_financial_dashboard | denied | denied (42501) | read succeeded |
| commercial_owner_support_dashboard | denied | denied (42501) | read succeeded |

The support dashboard response also passed validation for numeric open_cases, critical_cases, and overdue_cases metrics.

## Scope and limitations

- This was a disposable local Supabase environment, not the production project.
- No production rows were read or modified; no production RPC was called.
- The owner identity and test data were synthetic and local to the runner.
- This verifies the selected migration dependency slice and the five RPC authorization/read contracts in local runtime.
- It does not prove browser integration, live production connectivity, production owner identity behavior, full historical migration replay, write operations, or commercial readiness.
- No merge to main was performed.

## Next safe step

Prepare a browser-side, in-memory test-session injection path for the preview. Do not embed credentials or tokens in the repository, HTML, URL, or localStorage. Keep the preview disconnected until a real isolated test project and a temporary test owner session are supplied through a secure runtime channel.
