# pg_net security and operations review

Status: **read-only assessment; no extension, grant, cron, webhook, or production changes made**.

## Live findings (2026-12-29)

- Installed extension: `pg_net 0.20.4`, recorded in the `public` extension namespace. Its objects/functions live in schema `net`.
- Supabase Security Advisor reports `extension_in_public` for `pg_net`.
- Default grants currently resolve as follows: `anon` and `authenticated` have `USAGE` on schema `net`, `EXECUTE` on `net.http_get/http_post/http_delete`, and table privileges on the request queue/response tables.
- The roles `anon` and `authenticated` are not LOGIN roles. The login-capable roles observed are Supabase-managed roles and `postgres`; no custom login role was found.
- Current queue size: 0 pending requests. Stored response rows: 360.
- One active cron job, `maaref-notification-dispatch-every-minute`, runs every minute and calls `net.http_post`. Therefore pg_net is actively used by notification dispatch and must not be dropped casually.
- `commercial` schema: 26 tables have RLS enabled and no policies; `anon` and `authenticated` have no USAGE on that schema and no SELECT on the sampled support table. These appear intentionally private, not a missing-public-policy issue.

## Correct interpretation

Supabase's current documentation explains that the `net` schema is not exposed through the Data API by default, and `anon`/`authenticated` cannot establish direct database connections. Thus the inherited grants alone do **not** prove that a browser user can read or enqueue pg_net requests through the public API.

However, any custom LOGIN role with access to `net` could read queued request headers and interact with pg_net. The project's PostgREST exposed-schema setting could not be verified from the connected project metadata in this session, so the `net` schema's actual API exposure remains **unconfirmed**. Verify it in Dashboard → API → Exposed schemas before any change.

## Safe remediation sequence

1. Confirm `net` is not listed in PostgREST exposed schemas. If it is exposed, remove it from the exposed list and verify REST requests cannot address `net.http_request_queue` or `net._http_response`.
2. Keep all application calls to `net.http_post` inside trusted server-side functions/cron jobs; never call it from a browser client.
3. Do not attempt a blind `REVOKE` on Supabase-owned pg_net objects. Supabase documents that revokes can have no effect when grants were made by `supabase_admin`.
4. Do not drop/recreate pg_net now: it deletes queued requests and stored responses and may interrupt Database Webhooks. The active notification cron job must be preserved.
5. Schedule extension relocation as a controlled maintenance task only after checking Database Webhooks, all function/cron references, and whether the 360 stored responses need retention. Supabase documents recreating the non-relocatable extension in `extensions` as the supported way to clear the Advisor warning.
6. After any approved change, verify cron dispatch, notification queue drain, webhook delivery, and that `net` is still absent from exposed schemas.

## External documentation reviewed

- Supabase pg_net documentation: default `net` schema grants, Data API exposure behavior, extension placement, and the effect of dropping/recreating the extension.
- Supabase Knowledge Base: queued headers and the limitations of revoking grants on Supabase-owned pg_net objects.
- Supabase changelog: pg_net 1.0 changes the default PUBLIC grants and queue/response RLS behavior; this project is currently on 0.20.4, so do not assume those 1.0 protections are already installed.

No change is authorized by this review. Preserve the current notification cron job and do not alter production until the exposed-schema setting and migration impact are confirmed.
