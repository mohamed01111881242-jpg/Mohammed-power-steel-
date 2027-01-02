-- Contract guard for the bus trip -> booking row-lock order.
-- This is a static catalog assertion on disposable PostgreSQL, not a
-- multi-session concurrency test.
\set ON_ERROR_STOP on

DO $test$
DECLARE
  v_cancel oid := to_regprocedure('public.bus_cancel_booking(uuid)');
  v_status oid := to_regprocedure('public.bus_set_booking_status(uuid,text)');
  v_def text;
  v_trip_from integer;
  v_trip_lock integer;
  v_booking_from integer;
  v_booking_lock integer;
BEGIN
  IF v_cancel IS NULL OR v_status IS NULL THEN
    RAISE EXCEPTION 'bus cancellation or booking-status RPC is missing';
  END IF;

  FOREACH v_def IN ARRAY ARRAY[
    pg_get_functiondef(v_cancel),
    pg_get_functiondef(v_status)
  ]
  LOOP
    IF position('FOR UPDATE' IN upper(v_def)) = 0
       OR position('FROM PUBLIC.BUS_TRIPS' IN upper(v_def)) = 0
       OR position('FROM PUBLIC.BUS_BOOKINGS' IN upper(v_def)) = 0 THEN
      RAISE EXCEPTION 'bus mutation must lock its trip and booking rows';
    END IF;

    -- First booking-table read only discovers the parent trip id and is
    -- deliberately unlocked. The trip row must then be locked before the
    -- later booking-row SELECT ... FOR UPDATE.
    v_trip_from := position('FROM PUBLIC.BUS_TRIPS' IN upper(v_def));
    v_trip_lock := v_trip_from
      + position('FOR UPDATE' IN upper(substring(v_def FROM v_trip_from)));
    v_booking_from := v_trip_lock
      + position('FROM PUBLIC.BUS_BOOKINGS' IN upper(substring(v_def FROM v_trip_lock + 1)));
    IF v_trip_from = 0 OR v_trip_lock <= v_trip_from OR v_booking_from <= v_trip_lock THEN
      RAISE EXCEPTION 'bus mutation must acquire the trip lock before its booking lock';
    END IF;
    v_booking_lock := v_booking_from
      + position('FOR UPDATE' IN upper(substring(v_def FROM v_booking_from)));
    IF v_booking_lock <= v_booking_from OR v_booking_lock <= v_trip_lock THEN
      RAISE EXCEPTION 'booking row lock must follow the trip row lock';
    END IF;
  END LOOP;

  IF NOT (SELECT prosecdef AND proconfig @> ARRAY['search_path=""'] FROM pg_proc WHERE oid=v_cancel)
     OR NOT (SELECT prosecdef AND proconfig @> ARRAY['search_path=""'] FROM pg_proc WHERE oid=v_status) THEN
    RAISE EXCEPTION 'bus mutation RPCs must remain SECURITY DEFINER with empty search_path';
  END IF;
END
$test$;
