-- Catalog and function-contract checks for bus route-segment booking.
-- Disposable migration replay only; no application rows are changed.
\set ON_ERROR_STOP on

DO $test$
DECLARE
  v_book oid := to_regprocedure('public.bus_book_seats(uuid,integer,double precision,double precision,text,double precision,double precision,text)');
  v_wait oid := to_regprocedure('public.bus_join_waitlist(uuid,integer,double precision,double precision,text,double precision,double precision,text)');
  v_promote oid := to_regprocedure('private.promote_bus_waitlist(uuid)');
  v_cancel oid := to_regprocedure('public.bus_cancel_booking(uuid)');
  v_def text;
  v_lock integer;
  v_capacity integer;
BEGIN
  IF v_book IS NULL OR v_wait IS NULL OR v_promote IS NULL OR v_cancel IS NULL THEN
    RAISE EXCEPTION 'one or more route-segment bus RPCs are missing';
  END IF;

  IF NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='bus_bookings' AND column_name='dropoff_lat'
     )
     OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='bus_bookings' AND column_name='dropoff_lng'
     )
     OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='bus_bookings' AND column_name='dropoff_label'
     )
     OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='bus_waitlist' AND column_name='dropoff_lat'
     )
     OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='bus_waitlist' AND column_name='dropoff_lng'
     )
     OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='bus_waitlist' AND column_name='dropoff_label'
     ) THEN
    RAISE EXCEPTION 'route-segment destination snapshot columns are missing from bookings or waitlist';
  END IF;

  IF NOT has_function_privilege('authenticated',v_book,'EXECUTE')
     OR has_function_privilege('anon',v_book,'EXECUTE') THEN
    RAISE EXCEPTION 'route-segment booking RPC must be authenticated-only';
  END IF;
  IF NOT has_function_privilege('authenticated',v_wait,'EXECUTE')
     OR has_function_privilege('anon',v_wait,'EXECUTE') THEN
    RAISE EXCEPTION 'bus waitlist RPC must be authenticated-only';
  END IF;
  IF has_function_privilege('authenticated',v_promote,'EXECUTE')
     OR has_function_privilege('anon',v_promote,'EXECUTE')
     OR has_function_privilege('service_role',v_promote,'EXECUTE') THEN
    RAISE EXCEPTION 'waitlist promotion must remain private to its owning definer routines';
  END IF;

  IF NOT (SELECT prosecdef AND proconfig @> ARRAY['search_path=""'] FROM pg_proc WHERE oid=v_book)
     OR NOT (SELECT prosecdef AND proconfig @> ARRAY['search_path=""'] FROM pg_proc WHERE oid=v_wait)
     OR NOT (SELECT prosecdef AND proconfig @> ARRAY['search_path=""'] FROM pg_proc WHERE oid=v_promote)
     OR NOT (SELECT prosecdef AND proconfig @> ARRAY['search_path=""'] FROM pg_proc WHERE oid=v_cancel) THEN
    RAISE EXCEPTION 'bus booking and waitlist functions must be SECURITY DEFINER with empty search_path';
  END IF;

  v_def := pg_get_functiondef(v_book);
  v_lock := position('FOR UPDATE' IN upper(v_def));
  v_capacity := position('bus_segment_available_seats' IN v_def);
  IF v_lock=0 OR v_capacity=0 OR v_lock>v_capacity THEN
    RAISE EXCEPTION 'bus booking must lock the trip before checking segment capacity';
  END IF;
  IF position('platform_feature_is_enabled' IN v_def)=0
     OR position('bus_service' IN v_def)=0 THEN
    RAISE EXCEPTION 'bus booking must respect the owner-controlled feature flag';
  END IF;

  v_def := pg_get_functiondef(v_wait);
  v_lock := position('FOR UPDATE' IN upper(v_def));
  v_capacity := position('bus_segment_available_seats' IN v_def);
  IF v_lock=0 OR v_capacity=0 OR v_lock>v_capacity THEN
    RAISE EXCEPTION 'waitlist join must lock the trip before checking segment capacity';
  END IF;
  IF position('platform_feature_is_enabled' IN v_def)=0
     OR position('bus_service' IN v_def)=0 THEN
    RAISE EXCEPTION 'bus waitlist must respect the owner-controlled feature flag';
  END IF;

  v_def := pg_get_functiondef(v_promote);
  IF position('FOR UPDATE' IN upper(v_def))=0
     OR position('FOR UPDATE SKIP LOCKED' IN upper(v_def))=0
     OR position('bus_refresh_trip_capacity' IN v_def)=0 THEN
    RAISE EXCEPTION 'waitlist promotion must serialize the trip, skip locked queue rows, and refresh capacity';
  END IF;

  v_def := pg_get_functiondef(v_cancel);
  IF position('FOR UPDATE' IN upper(v_def))=0
     OR position('promote_bus_waitlist' IN v_def)=0
     OR position('bus_refresh_trip_capacity' IN v_def)=0 THEN
    RAISE EXCEPTION 'bus cancellation must lock and refresh capacity before promoting the waitlist';
  END IF;
END
$test$;
