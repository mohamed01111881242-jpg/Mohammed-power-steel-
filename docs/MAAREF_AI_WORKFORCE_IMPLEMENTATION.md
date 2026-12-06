# Maaref AI Workforce — Implementation Plan

## Scope
Internal Maaref operations only. Initial team: executive lead, customer care, sales/subscriptions, marketing, finance, delivery/bus operations, technical support, data quality/analysis, and data-entry specialist.

## Current branch deliverable
- Arabic RTL workforce workspace with responsive employee cards and animated avatars.
- Individual employee chat window and team meeting participant selector.
- Tasks and reporting sections.
- Owner-only entry check uses `memberships.member_role = 'owner'`.
- Explicit preview labels: messages and meetings are local demo interactions, not live AI inference, persistent cross-device chat, or audio/video.

## Backend foundation added in this branch
- Added `supabase/functions/maaref-ai-workforce/index.ts` as an owner-authenticated Edge Function.
- Supported API actions: list enabled employees, create an assigned task, create an agenda-based meeting with selected employees, and send a message to an individual employee.
- Authentication uses the caller's Supabase session and checks `memberships.member_role = 'owner'` in the database; no user-editable metadata is trusted.
- Conversations and messages use the caller-scoped Supabase client so RLS remains in force. AI inference uses the server-side `OPENAI_API_KEY`; the model can be set with `OPENAI_MODEL` (default: `gpt-5-mini`).
- The function is committed to this review branch only. It has NOT been deployed. The SQL schema has NOT been applied. No provider key was added.
- Until the schema and secrets are configured, the endpoint intentionally returns a setup error instead of pretending the employees are live.

## Production architecture before activation
1. Persist employee definitions, task assignments, conversations, messages, meetings, attendance, and audit events in Supabase.
2. Enable RLS on every exposed table. Restrict all workforce records to the platform owner/admin identity; never rely on user-editable profile metadata for authorization.
3. Route AI calls through a Supabase Edge Function. Keep provider API keys in server-side secrets only; never ship service-role or model keys to browser code.
4. Give each agent a versioned role prompt, allowed tools, explicit prohibited actions, confidence thresholds, and escalation rules.
5. Require owner approval for spending, external campaigns, refunds, wallet/ledger mutations, account suspension, deletion, permission changes, and production configuration.
6. Log every tool call, approval, rejection, and data mutation with actor, timestamp, target, and outcome.
7. Implement conversation memory with scoped retrieval; agents may only read the minimum data required for their assigned task.
8. Use Supabase Realtime for cross-device message updates after RLS and publication configuration are tested.

## Meeting modes
- Phase A: agenda-based asynchronous team meeting. Agents submit structured status, blockers, recommendations, and handoffs; executive agent produces minutes.
- Phase B: live text room with realtime messages and explicit participant turns.
- Phase C: optional voice/video only after choosing and integrating a supported provider; browser microphone/camera permissions and retention controls must be explicit.

## Acceptance tests
- Non-owner account is denied.
- Owner can open the workspace and see the nine approved roles.
- Each agent can only access data allowed by its role.
- Messages persist across reloads and authorized devices.
- Meeting minutes identify source records and mark unknowns rather than inventing status.
- No external action occurs without the required approval.
- Audit events are written for every sensitive action.
- No secret/service-role key appears in frontend assets or repository history.

## Honest current status
This PR now contains the frontend foundation, a reviewed-draft persistence schema, and an owner-authenticated Edge Function implementation. It is still not a production AI workforce: the schema has not been applied, the function has not been deployed, OPENAI_API_KEY has not been configured, Realtime is not connected, and end-to-end/browser tests remain outstanding.
