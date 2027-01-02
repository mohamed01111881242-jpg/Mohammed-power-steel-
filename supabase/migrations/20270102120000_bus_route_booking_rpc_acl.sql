-- Restrict the route-segment booking overload and waitlist promotion to their intended callers.
-- These are new functions; PostgreSQL otherwise grants EXECUTE to PUBLIC by default.

DO $acl$
BEGIN
  IF to_regprocedure('public.bus_book_seats(uuid,integer,double precision,double precision,text,double precision,double precision,text)') IS NULL THEN
    RAISE EXCEPTION 'route-segment bus booking RPC is missing';
  END IF;
  IF to_regprocedure('public.bus_join_waitlist(uuid,integer,double precision,double precision,text,double precision,double precision,text)') IS NULL THEN
    RAISE EXCEPTION 'bus waitlist RPC is missing';
  END IF;
  IF to_regprocedure('private.promote_bus_waitlist(uuid)') IS NULL THEN
    RAISE EXCEPTION 'private bus waitlist promotion function is missing';
  END IF;
END
$acl$;

REVOKE ALL ON FUNCTION public.bus_book_seats(uuid,integer,double precision,double precision,text,double precision,double precision,text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.bus_book_seats(uuid,integer,double precision,double precision,text,double precision,double precision,text)
  TO authenticated;

REVOKE ALL ON FUNCTION public.bus_join_waitlist(uuid,integer,double precision,double precision,text,double precision,double precision,text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.bus_join_waitlist(uuid,integer,double precision,double precision,text,double precision,double precision,text)
  TO authenticated;

REVOKE ALL ON FUNCTION private.promote_bus_waitlist(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
