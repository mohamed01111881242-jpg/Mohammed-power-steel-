
-- The invoker functions use SELECT * into rowtype; RLS remains the row boundary.
REVOKE ALL ON TABLE public.organization_operating_hours FROM anon, authenticated;
REVOKE ALL ON TABLE public.restaurant_operating_hours FROM anon, authenticated;
GRANT SELECT ON TABLE public.organization_operating_hours TO authenticated;
GRANT SELECT ON TABLE public.restaurant_operating_hours TO authenticated;
