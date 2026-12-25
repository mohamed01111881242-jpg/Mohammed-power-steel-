
-- Internal helper reveals courier shift start times for arbitrary user IDs.
-- Its callers are SECURITY DEFINER routines; clients must not invoke it directly.
revoke execute on function private.courier_shift_start_time(uuid, text, uuid, date, time without time zone)
from public, anon, authenticated;
