
-- These authorization helpers are used by authenticated RLS policies and internal routines.
-- Anonymous callers have no legitimate reason to probe membership or conversation access.
revoke execute on function private.is_org_member(uuid) from public, anon;
revoke execute on function private.can_access_maaref_conversation(uuid) from public, anon;
