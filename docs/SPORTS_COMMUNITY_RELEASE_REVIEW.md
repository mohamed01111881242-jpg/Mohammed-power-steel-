# Maaref Sports Community — isolated release review

## Scope
This is a separate, fail-closed community feature from venue bookings. It adds competitions, leagues, teams, captaincy, QR invitations, fixture scheduling, match results and standings. It does not require online customer payment and does not change the venue cash-collection policy.

## Data and authorization
- `sports_community` is inserted disabled by default.
- All community tables have RLS enabled and direct anon/authenticated table privileges revoked.
- Reads and writes are exposed through narrowly scoped `SECURITY DEFINER` RPCs with an empty search path.
- Competition creation, fixture scheduling, result recording, competition status changes and feature activation require platform-admin membership.
- Team creation and QR joining require an authenticated user and an open competition.
- A user may join only one team per competition; advisory transaction locks serialize membership attempts.
- Team creation locks the competition row to enforce the maximum team count.
- QR invitation joins lock the target team to enforce team capacity.
- Only the captain may remove a player; captain self-removal is rejected.
- Team roster reads are restricted to team members and platform administrators.
- Match results are accepted only through the platform-admin RPC; standings award 3 points for a win and 1 for a draw.

## Customer flow
1. Sign in and browse open competitions by city and sport.
2. Create a team and become its captain.
3. Share the generated QR invitation link with players.
4. Players sign in and scan/open the link to join while registration remains open and the team has capacity.
5. Members see their roster; captains can remove players.
6. View scheduled matches, completed scores and league standings.

## Owner/admin flow
- Platform administrators create competitions, set format, city, venue, start/end, team size and maximum teams.
- Administrators open or close registration, schedule matches, record results, and enable/disable the community feature.
- The feature switch is audited through the existing platform feature-control audit trigger.

## Release gate
- Keep `sports_bookings` and `sports_community` disabled until separate approval.
- Run full disposable migration replay and browser acceptance on the latest branch head.
- Verify cross-user and cross-team isolation, duplicate QR joins, capacity enforcement, concurrent membership, admin-only actions and standings.
- Do not apply the migration to production or expose the page in the customer main navigation before approval.
