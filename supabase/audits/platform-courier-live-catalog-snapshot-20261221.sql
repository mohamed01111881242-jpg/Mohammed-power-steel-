-- READ-ONLY LIVE CATALOG SNAPSHOT — GENERATED 2026-12-21
-- Source: Supabase PostgreSQL catalogs for project llkxjglbxxsrhagjfhqx
-- Scope: ten platform/free-courier tables only.
-- This is NOT the original migration history and is NOT a standalone replay script.
-- It captures current columns/defaults, constraints, indexes, RLS enablement,
-- current policies, authenticated column SELECT grants, and service_role table grants.
-- It does NOT include dependent schemas/tables, functions, function ACLs, triggers,
-- extension setup, all dependent objects, or exact historical migration semantics.
-- Review dependencies and compare against the remaining source migrations before use.
-- No production data was exported. No production object was changed.

CREATE TABLE public.platform_courier_leave_requests (id uuid DEFAULT gen_random_uuid() NOT NULL,
  courier_user_id uuid NOT NULL,
  request_type text NOT NULL,
  starts_at timestamp with time zone NOT NULL,
  ends_at timestamp with time zone NOT NULL,
  reason text DEFAULT ''::text NOT NULL,
  status text DEFAULT 'pending'::text NOT NULL,
  reviewed_by uuid,
  reviewed_at timestamp with time zone,
  review_reason text DEFAULT ''::text NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.platform_courier_operating_hours (user_id uuid NOT NULL,
  weekday smallint NOT NULL,
  opens_at time without time zone DEFAULT '09:00:00'::time without time zone NOT NULL,
  closes_at time without time zone DEFAULT '02:00:00'::time without time zone NOT NULL,
  is_off boolean DEFAULT false NOT NULL,
  timezone text DEFAULT 'Africa/Cairo'::text NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.platform_courier_payout_requests (id uuid DEFAULT gen_random_uuid() NOT NULL,
  courier_user_id uuid NOT NULL,
  amount_egp numeric(12,2) NOT NULL,
  note text DEFAULT ''::text NOT NULL,
  status text DEFAULT 'pending'::text NOT NULL,
  reviewed_by uuid,
  reviewed_at timestamp with time zone,
  review_note text DEFAULT ''::text NOT NULL,
  paid_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.platform_courier_presence (user_id uuid NOT NULL,
  is_available boolean DEFAULT false NOT NULL,
  current_latitude double precision,
  current_longitude double precision,
  current_city text,
  location_permission text DEFAULT 'unknown'::text NOT NULL,
  last_seen_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.platform_courier_profiles (user_id uuid NOT NULL,
  display_name text NOT NULL,
  phone text DEFAULT ''::text NOT NULL,
  vehicle_type text DEFAULT ''::text NOT NULL,
  service_areas text[] DEFAULT '{}'::text[] NOT NULL,
  approval_status text DEFAULT 'pending'::text NOT NULL,
  reviewed_by uuid,
  reviewed_at timestamp with time zone,
  review_note text DEFAULT ''::text NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.platform_courier_response_metrics (user_id uuid NOT NULL,
  response_score numeric(5,2) DEFAULT 100 NOT NULL,
  missed_offers integer DEFAULT 0 NOT NULL,
  late_seconds_total bigint DEFAULT 0 NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.platform_courier_wallet_ledger (id uuid DEFAULT gen_random_uuid() NOT NULL,
  courier_user_id uuid NOT NULL,
  delivery_request_id uuid,
  entry_type text NOT NULL,
  amount_egp numeric(12,2) NOT NULL,
  status text DEFAULT 'pending'::text NOT NULL,
  description text DEFAULT ''::text NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.platform_delivery_assignments (id uuid DEFAULT gen_random_uuid() NOT NULL,
  delivery_request_id uuid NOT NULL,
  courier_user_id uuid NOT NULL,
  status text DEFAULT 'offered'::text NOT NULL,
  offered_at timestamp with time zone DEFAULT now() NOT NULL,
  responded_at timestamp with time zone,
  picked_up_at timestamp with time zone,
  delivered_at timestamp with time zone,
  updated_at timestamp with time zone DEFAULT now() NOT NULL);
CREATE TABLE public.platform_delivery_dispatch_attempts (id uuid DEFAULT gen_random_uuid() NOT NULL,
  delivery_request_id uuid NOT NULL,
  assignment_id uuid NOT NULL,
  courier_user_id uuid NOT NULL,
  attempt_number integer NOT NULL,
  offered_at timestamp with time zone DEFAULT now() NOT NULL,
  expires_at timestamp with time zone DEFAULT (now() + '00:00:45'::interval) NOT NULL,
  responded_at timestamp with time zone,
  outcome text DEFAULT 'offered'::text NOT NULL);
CREATE TABLE public.platform_delivery_events (id uuid DEFAULT gen_random_uuid() NOT NULL,
  assignment_id uuid NOT NULL,
  actor_user_id uuid,
  event_type text NOT NULL,
  details jsonb DEFAULT '{}'::jsonb NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL);
ALTER TABLE ONLY public.platform_courier_leave_requests ADD CONSTRAINT platform_courier_leave_requests_check CHECK (ends_at > starts_at);
ALTER TABLE ONLY public.platform_courier_leave_requests ADD CONSTRAINT platform_courier_leave_requests_courier_user_id_fkey FOREIGN KEY (courier_user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.platform_courier_leave_requests ADD CONSTRAINT platform_courier_leave_requests_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.platform_courier_leave_requests ADD CONSTRAINT platform_courier_leave_requests_request_type_check CHECK (request_type = ANY (ARRAY['planned_leave'::text, 'emergency_leave'::text, 'temporary_pause'::text]));
ALTER TABLE ONLY public.platform_courier_leave_requests ADD CONSTRAINT platform_courier_leave_requests_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES auth.users(id);
ALTER TABLE ONLY public.platform_courier_leave_requests ADD CONSTRAINT platform_courier_leave_requests_status_check CHECK (status = ANY (ARRAY['pending'::text, 'approved'::text, 'rejected'::text, 'cancelled'::text]));
ALTER TABLE ONLY public.platform_courier_operating_hours ADD CONSTRAINT platform_courier_operating_hours_pkey PRIMARY KEY (user_id, weekday);
ALTER TABLE ONLY public.platform_courier_operating_hours ADD CONSTRAINT platform_courier_operating_hours_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.platform_courier_operating_hours ADD CONSTRAINT platform_courier_operating_hours_weekday_check CHECK (weekday >= 0 AND weekday <= 6);
ALTER TABLE ONLY public.platform_courier_payout_requests ADD CONSTRAINT platform_courier_payout_requests_amount_egp_check CHECK (amount_egp > 0::numeric);
ALTER TABLE ONLY public.platform_courier_payout_requests ADD CONSTRAINT platform_courier_payout_requests_courier_user_id_fkey FOREIGN KEY (courier_user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.platform_courier_payout_requests ADD CONSTRAINT platform_courier_payout_requests_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.platform_courier_payout_requests ADD CONSTRAINT platform_courier_payout_requests_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES auth.users(id);
ALTER TABLE ONLY public.platform_courier_payout_requests ADD CONSTRAINT platform_courier_payout_requests_status_check CHECK (status = ANY (ARRAY['pending'::text, 'approved'::text, 'rejected'::text, 'paid'::text]));
ALTER TABLE ONLY public.platform_courier_presence ADD CONSTRAINT platform_courier_presence_check CHECK ((current_latitude IS NULL) = (current_longitude IS NULL));
ALTER TABLE ONLY public.platform_courier_presence ADD CONSTRAINT platform_courier_presence_current_latitude_check CHECK (current_latitude IS NULL OR current_latitude >= '-90'::integer::double precision AND current_latitude <= 90::double precision);
ALTER TABLE ONLY public.platform_courier_presence ADD CONSTRAINT platform_courier_presence_current_longitude_check CHECK (current_longitude IS NULL OR current_longitude >= '-180'::integer::double precision AND current_longitude <= 180::double precision);
ALTER TABLE ONLY public.platform_courier_presence ADD CONSTRAINT platform_courier_presence_location_permission_check CHECK (location_permission = ANY (ARRAY['unknown'::text, 'granted'::text, 'denied'::text, 'disabled'::text]));
ALTER TABLE ONLY public.platform_courier_presence ADD CONSTRAINT platform_courier_presence_pkey PRIMARY KEY (user_id);
ALTER TABLE ONLY public.platform_courier_presence ADD CONSTRAINT platform_courier_presence_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.platform_courier_profiles ADD CONSTRAINT platform_courier_profiles_approval_status_check CHECK (approval_status = ANY (ARRAY['pending'::text, 'approved'::text, 'suspended'::text, 'rejected'::text]));
ALTER TABLE ONLY public.platform_courier_profiles ADD CONSTRAINT platform_courier_profiles_pkey PRIMARY KEY (user_id);
ALTER TABLE ONLY public.platform_courier_profiles ADD CONSTRAINT platform_courier_profiles_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES auth.users(id);
ALTER TABLE ONLY public.platform_courier_profiles ADD CONSTRAINT platform_courier_profiles_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.platform_courier_response_metrics ADD CONSTRAINT platform_courier_response_metrics_late_seconds_total_check CHECK (late_seconds_total >= 0);
ALTER TABLE ONLY public.platform_courier_response_metrics ADD CONSTRAINT platform_courier_response_metrics_missed_offers_check CHECK (missed_offers >= 0);
ALTER TABLE ONLY public.platform_courier_response_metrics ADD CONSTRAINT platform_courier_response_metrics_pkey PRIMARY KEY (user_id);
ALTER TABLE ONLY public.platform_courier_response_metrics ADD CONSTRAINT platform_courier_response_metrics_response_score_check CHECK (response_score >= 0::numeric AND response_score <= 100::numeric);
ALTER TABLE ONLY public.platform_courier_response_metrics ADD CONSTRAINT platform_courier_response_metrics_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.platform_courier_wallet_ledger ADD CONSTRAINT platform_courier_wallet_ledger_courier_user_id_fkey FOREIGN KEY (courier_user_id) REFERENCES auth.users(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.platform_courier_wallet_ledger ADD CONSTRAINT platform_courier_wallet_ledger_delivery_request_id_fkey FOREIGN KEY (delivery_request_id) REFERENCES service_requests(id) ON DELETE SET NULL;
ALTER TABLE ONLY public.platform_courier_wallet_ledger ADD CONSTRAINT platform_courier_wallet_ledger_entry_type_check CHECK (entry_type = ANY (ARRAY['earning'::text, 'bonus'::text, 'adjustment'::text, 'deduction'::text]));
ALTER TABLE ONLY public.platform_courier_wallet_ledger ADD CONSTRAINT platform_courier_wallet_ledger_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.platform_courier_wallet_ledger ADD CONSTRAINT platform_courier_wallet_ledger_status_check CHECK (status = ANY (ARRAY['pending'::text, 'approved'::text, 'paid'::text, 'reversed'::text]));
ALTER TABLE ONLY public.platform_delivery_assignments ADD CONSTRAINT platform_delivery_assignments_courier_user_id_fkey FOREIGN KEY (courier_user_id) REFERENCES auth.users(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.platform_delivery_assignments ADD CONSTRAINT platform_delivery_assignments_delivery_request_id_fkey FOREIGN KEY (delivery_request_id) REFERENCES service_requests(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.platform_delivery_assignments ADD CONSTRAINT platform_delivery_assignments_delivery_request_id_key UNIQUE (delivery_request_id);
ALTER TABLE ONLY public.platform_delivery_assignments ADD CONSTRAINT platform_delivery_assignments_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.platform_delivery_assignments ADD CONSTRAINT platform_delivery_assignments_status_check CHECK (status = ANY (ARRAY['offered'::text, 'accepted'::text, 'declined'::text, 'heading_to_pickup'::text, 'picked_up'::text, 'heading_to_customer'::text, 'delivered'::text, 'failed'::text]));
ALTER TABLE ONLY public.platform_delivery_dispatch_attempts ADD CONSTRAINT platform_delivery_dispatch_at_delivery_request_id_attempt_n_key UNIQUE (delivery_request_id, attempt_number);
ALTER TABLE ONLY public.platform_delivery_dispatch_attempts ADD CONSTRAINT platform_delivery_dispatch_at_delivery_request_id_courier_u_key UNIQUE (delivery_request_id, courier_user_id);
ALTER TABLE ONLY public.platform_delivery_dispatch_attempts ADD CONSTRAINT platform_delivery_dispatch_attempts_assignment_id_fkey FOREIGN KEY (assignment_id) REFERENCES platform_delivery_assignments(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.platform_delivery_dispatch_attempts ADD CONSTRAINT platform_delivery_dispatch_attempts_attempt_number_check CHECK (attempt_number > 0);
ALTER TABLE ONLY public.platform_delivery_dispatch_attempts ADD CONSTRAINT platform_delivery_dispatch_attempts_courier_user_id_fkey FOREIGN KEY (courier_user_id) REFERENCES auth.users(id) ON DELETE RESTRICT;
ALTER TABLE ONLY public.platform_delivery_dispatch_attempts ADD CONSTRAINT platform_delivery_dispatch_attempts_delivery_request_id_fkey FOREIGN KEY (delivery_request_id) REFERENCES service_requests(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.platform_delivery_dispatch_attempts ADD CONSTRAINT platform_delivery_dispatch_attempts_outcome_check CHECK (outcome = ANY (ARRAY['offered'::text, 'accepted'::text, 'rejected'::text, 'no_response'::text, 'cancelled'::text]));
ALTER TABLE ONLY public.platform_delivery_dispatch_attempts ADD CONSTRAINT platform_delivery_dispatch_attempts_pkey PRIMARY KEY (id);
ALTER TABLE ONLY public.platform_delivery_events ADD CONSTRAINT platform_delivery_events_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES auth.users(id);
ALTER TABLE ONLY public.platform_delivery_events ADD CONSTRAINT platform_delivery_events_assignment_id_fkey FOREIGN KEY (assignment_id) REFERENCES platform_delivery_assignments(id) ON DELETE CASCADE;
ALTER TABLE ONLY public.platform_delivery_events ADD CONSTRAINT platform_delivery_events_pkey PRIMARY KEY (id);
CREATE INDEX IF NOT EXISTS platform_courier_leave_active_idx ON public.platform_courier_leave_requests USING btree (courier_user_id, status, starts_at, ends_at);
CREATE INDEX IF NOT EXISTS platform_courier_payout_status_idx ON public.platform_courier_payout_requests USING btree (status, created_at DESC);
CREATE INDEX IF NOT EXISTS platform_courier_presence_available_idx ON public.platform_courier_presence USING btree (is_available, last_seen_at DESC);
CREATE INDEX IF NOT EXISTS platform_courier_profiles_approval_idx ON public.platform_courier_profiles USING btree (approval_status);
CREATE INDEX IF NOT EXISTS platform_delivery_assignments_courier_idx ON public.platform_delivery_assignments USING btree (courier_user_id, status);
CREATE INDEX IF NOT EXISTS platform_delivery_attempts_request_idx ON public.platform_delivery_dispatch_attempts USING btree (delivery_request_id, attempt_number DESC);
ALTER TABLE public.platform_courier_leave_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_courier_operating_hours ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_courier_payout_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_courier_presence ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_courier_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_courier_response_metrics ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_courier_wallet_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_delivery_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_delivery_dispatch_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_delivery_events ENABLE ROW LEVEL SECURITY;
CREATE POLICY platform_courier_leave_self_read ON public.platform_courier_leave_requests AS permissive FOR SELECT TO authenticated USING ((courier_user_id = ( SELECT auth.uid() AS uid)));
CREATE POLICY platform_courier_hours_self_read ON public.platform_courier_operating_hours AS permissive FOR SELECT TO authenticated USING ((user_id = ( SELECT auth.uid() AS uid)));
CREATE POLICY platform_courier_payouts_self_read ON public.platform_courier_payout_requests AS permissive FOR SELECT TO authenticated USING ((courier_user_id = ( SELECT auth.uid() AS uid)));
CREATE POLICY platform_courier_presence_self_read ON public.platform_courier_presence AS permissive FOR SELECT TO authenticated USING ((user_id = ( SELECT auth.uid() AS uid)));
CREATE POLICY platform_courier_profile_self_read ON public.platform_courier_profiles AS permissive FOR SELECT TO authenticated USING ((user_id = ( SELECT auth.uid() AS uid)));
CREATE POLICY platform_courier_wallet_self_read ON public.platform_courier_wallet_ledger AS permissive FOR SELECT TO authenticated USING ((courier_user_id = ( SELECT auth.uid() AS uid)));
CREATE POLICY platform_delivery_assignments_admin_read ON public.platform_delivery_assignments AS permissive FOR SELECT TO authenticated USING (admin_check_platform_permission('delivery.read'::text));
GRANT SELECT (id, courier_user_id, request_type, starts_at, ends_at, reason, status, review_reason, created_at) ON TABLE public.platform_courier_leave_requests TO authenticated;
GRANT SELECT (user_id, weekday, opens_at, closes_at, is_off, timezone) ON TABLE public.platform_courier_operating_hours TO authenticated;
GRANT SELECT (id, courier_user_id, amount_egp, note, status, review_note, paid_at, created_at) ON TABLE public.platform_courier_payout_requests TO authenticated;
GRANT SELECT (user_id, is_available, current_city, location_permission, last_seen_at) ON TABLE public.platform_courier_presence TO authenticated;
GRANT SELECT (user_id, display_name, phone, vehicle_type, service_areas, approval_status) ON TABLE public.platform_courier_profiles TO authenticated;
GRANT SELECT (id, courier_user_id, delivery_request_id, entry_type, amount_egp, status, description, created_at) ON TABLE public.platform_courier_wallet_ledger TO authenticated;
GRANT ALL PRIVILEGES ON TABLE public.platform_courier_leave_requests TO service_role;
GRANT ALL PRIVILEGES ON TABLE public.platform_courier_operating_hours TO service_role;
GRANT ALL PRIVILEGES ON TABLE public.platform_courier_payout_requests TO service_role;
GRANT ALL PRIVILEGES ON TABLE public.platform_courier_presence TO service_role;
GRANT ALL PRIVILEGES ON TABLE public.platform_courier_profiles TO service_role;
GRANT ALL PRIVILEGES ON TABLE public.platform_courier_response_metrics TO service_role;
GRANT ALL PRIVILEGES ON TABLE public.platform_courier_wallet_ledger TO service_role;
GRANT ALL PRIVILEGES ON TABLE public.platform_delivery_assignments TO service_role;
GRANT ALL PRIVILEGES ON TABLE public.platform_delivery_dispatch_attempts TO service_role;
GRANT ALL PRIVILEGES ON TABLE public.platform_delivery_events TO service_role;
