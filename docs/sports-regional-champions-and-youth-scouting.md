# معارف | منظومة الدوريات الإقليمية ودوري الأبطال واكتشاف المواهب

Status: approved product direction and implementation specification.
Target branch: feature/maaref-commercial-platform.
Database status: demo-only browser storage; no migration applied. This document does not authorize database changes, deployment, or merge to main.

## 1. Competition hierarchy by geography

- Organize competitions in a configurable hierarchy: country/region, governorate or major area, city/center, district/neighborhood, and local league.
- Each competition belongs to a season, sport, age/eligibility rules, geographic scope, organizer, and approved venues.
- Regional and local organizers can manage only competitions and teams within their assigned scope.
- A central Maaref competition administrator configures the season structure, regional qualification slots, competition regulations, and the final Champions competition.
- Example path: local district league -> city/area champions competition -> governorate/regional champions competition -> Maaref Champions League.
- Geography labels and levels must be configurable; the example is not a fixed list of Egyptian regions.

## 2. Qualification and Maaref Champions League

- At season setup, the central organizer defines the number of qualification places per region and the qualification method: regional champion, runner-up, league table, playoff, or a combination.
- A team qualifies only after its underlying results and final standings have been approved and the team satisfies roster and eligibility rules.
- Qualification is recorded as a traceable season-scoped achievement; duplicate qualification for the same competition place is prevented.
- The system supports direct qualification, reserve/waitlist places, and a playoff for additional places.
- The central organizer creates the Maaref Champions League from approved regional qualifiers.
- Competition formats are configurable: groups then knockout, straight knockout, or another supported format. Group draw, fixtures, venues, referees, results, standings, discipline, postponements, appeals, and final approval use the tournament engine.
- Draws must be auditable (draw event, eligible teams, constraints, timestamp, organizer, and published outcome). Re-draw is allowed only before approval and must preserve the previous draw in the audit log.
- Team history persists across seasons: region, participation, qualification, titles, runners-up, match record, and roster history.

## 3. Player identity and date of birth

- Every player profile and individual league application must collect a date of birth.
- Validate that the date is real and not in the future. Calculate age from date of birth using the competition's configured age-reference date (default: season eligibility cutoff), not a manually entered age.
- Keep full date of birth private. It must not appear on public player cards, public rosters, match pages, or ordinary captain/organizer lists. Show only the minimum age category needed for eligibility.
- Age categories and competition cutoffs are configurable by sport/competition. Under-17 scouting eligibility is evaluated against the configured reference date and must not be hard-coded to the visitor's current device clock in production.
- A player may participate in age-appropriate competitions according to the competition rules; the scouting pathway does not itself guarantee selection or professional placement.

## 4. Under-17 scouting pathway and safeguarding

- Players who are under 17 on the configured reference date may opt into a dedicated talent-discovery pathway.
- The player profile can include sport, position, preferred foot/role where relevant, playing history, verified team participation, match statistics, and optional highlight media subject to moderation and consent.
- A scouting profile is discoverable only to approved, authenticated scouts with explicit scouting permissions and only when the player and their parent/legal guardian have provided recorded consent.
- For minors, require guardian name and a guardian-controlled contact channel, record consent version, timestamp, scope, and withdrawal status. Do not expose guardian contact details to scouts or other users.
- Scouts can shortlist, request an assessment through Maaref, record structured observations, and submit a recommendation. Recommendations are not public and do not change team membership or competition eligibility.
- Any meeting, trial, direct contact, or transfer discussion involving a minor must be routed through the guardian and the authorized club/organizer workflow. No direct private messaging from a scout to a minor.
- Provide reporting, blocking, moderation, access logs, consent withdrawal, and a way to disable discovery immediately. Only the minimum necessary data is shared.
- A player under 17 without guardian consent can still use ordinary league registration subject to the competition's rules, but is not listed in scout discovery.
- Before production release, review applicable child-protection, privacy, consent, data-retention, and sports-governance requirements with qualified local counsel and the platform's safeguarding owner.

## 5. Match operations and official records

- Each fixture has assigned venue, kickoff time, referee crew, match official/recorder, and authorized team rosters.
- Authorized officials record goals, assists where enabled, substitutions, yellow/red cards, second-yellow dismissals, penalties, disallowed goals, match start/halftime/full-time, stoppages, postponements, abandonments, and disciplinary notes.
- Every event stores match time, recording official, creation timestamp, and correction history. Corrections never silently overwrite approved records.
- The referee submits the match report; the competition organizer approves the official result. Only approved results update standings, player statistics, qualification, and suspension calculations.
- Public match center shows score and approved events without exposing private player or minor contact details.
- Discipline rules (yellow-card thresholds, suspension lengths, appeal handling) are configured per competition.

## 6. Roles

- Central competition administrator: season, regional structure, qualification places, Champions League, and audit oversight.
- Regional organizer: competitions and qualifiers within assigned geography.
- Local organizer/venue: local league operations and assigned resources.
- Team captain: roster and team-side applications within their team.
- Referee and match recorder: assigned match events and report submission.
- Approved scout: consent-gated discovery and private evaluation workflow only.
- Player and guardian: profile, applications, consent and consent withdrawal.
- Public viewer: published fixtures, results, tables, and approved public statistics only.

## 7. Production safeguards and acceptance tests

- Tenant/region/season scopes are enforced server-side with RLS and authorization checks; hiding UI controls is not sufficient.
- All qualification, draw, result approval, roster, scout access, consent, and disciplinary actions are audited.
- Verify age calculation around birthdays and season cutoff dates, and reject future/invalid birth dates.
- Verify under-17 profiles without guardian consent never appear in scout search; withdrawing consent removes discoverability immediately.
- Verify scouts cannot retrieve date of birth, guardian contacts, private messages, or unrelated player records.
- Verify every team qualifier derives from approved standings and cannot be duplicated.
- Verify published draws and approved match reports are immutable except through audited correction workflows.
- Demo/localStorage behavior is illustrative only and is not a production identity, consent, safeguarding, or authorization mechanism.
- No Supabase schema change, migration, production deployment, or merge to main is authorized by this specification.
