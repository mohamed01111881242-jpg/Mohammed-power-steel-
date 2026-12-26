-- CI-only bootstrap for a table provisioned in the hosted project but absent from main's committed migration history.
-- Shape, constraints, indexes, RLS, policy, and grants were read from the production catalog.
CREATE TABLE public.maaref_temp_courier_settlements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  booking_id uuid NOT NULL REFERENCES public.maaref_temp_courier_bookings(id) ON DELETE RESTRICT,
  payer_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  payee_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  amount_egp numeric(12,2) NOT NULL CHECK (amount_egp > 0),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','paid','disputed','cancelled')),
  payment_method text NOT NULL DEFAULT 'cash_manual' CHECK (payment_method IN ('cash_manual','bank_transfer','wallet_manual')),
  payment_reference text,
  paid_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT maaref_temp_courier_settlements_booking_id_key UNIQUE (booking_id),
  CONSTRAINT maaref_temp_courier_settlements_parties_differ CHECK (payer_user_id <> payee_user_id)
);
CREATE INDEX maaref_temp_courier_settlements_payee_idx
  ON public.maaref_temp_courier_settlements(payee_user_id,status,created_at DESC);
ALTER TABLE public.maaref_temp_courier_settlements ENABLE ROW LEVEL SECURITY;
CREATE POLICY maaref_temp_settlement_participant_read
  ON public.maaref_temp_courier_settlements
  FOR SELECT TO authenticated
  USING (
    payer_user_id=(SELECT auth.uid())
    OR payee_user_id=(SELECT auth.uid())
    OR EXISTS (
      SELECT 1
      FROM public.maaref_temp_courier_bookings b
      JOIN public.memberships m ON m.organization_id=b.requester_organization_id
      WHERE b.id=maaref_temp_courier_settlements.booking_id
        AND m.user_id=(SELECT auth.uid())
        AND m.member_role IN ('owner','admin','manager')
    )
  );
REVOKE ALL ON public.maaref_temp_courier_settlements FROM anon,authenticated;
GRANT SELECT ON public.maaref_temp_courier_settlements TO authenticated;
GRANT ALL ON public.maaref_temp_courier_settlements TO service_role;
