# Maaref AI Workforce — Implementation Plan

## Scope
Internal Maaref operations only. Initial team: executive lead, customer care, sales/subscriptions, marketing, finance, delivery/bus operations, technical support, data quality/analysis, and data-entry specialist.

## Current branch deliverable
- Arabic RTL workforce workspace with responsive employee cards and animated avatars.
- Individual employee chat window and team meeting participant selector.
- Tasks and reporting sections.
- Owner-only entry check uses `memberships.member_role = 'owner'`.
- Explicit preview labels: messages and meetings are local demo interactions, not live AI inference, persistent cross-device chat, or audio/video.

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
This PR is a frontend foundation and demo interaction layer. It is not yet a production AI workforce. Backend schema, Edge Function orchestration, persistent realtime conversations, model provider configuration, and end-to-end tests remain to be implemented and verified.
