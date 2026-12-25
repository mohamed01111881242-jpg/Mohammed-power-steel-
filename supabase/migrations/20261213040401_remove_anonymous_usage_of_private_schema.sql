
-- The private schema is not in PostgREST's exposed schema list.
-- Remove its default PUBLIC/anonymous schema access while retaining app/service use.
revoke usage on schema private from public;
grant usage on schema private to authenticated, service_role, postgres;
