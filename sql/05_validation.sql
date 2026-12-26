-- Phase 5: final grants and validation checks.

REVOKE ALL ON public.wash_tickets FROM PUBLIC, anon;
GRANT SELECT ON public.wash_tickets TO anon;
GRANT INSERT ON public.wash_tickets TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.wash_tickets TO authenticated;

REVOKE ALL ON public.washes FROM PUBLIC;
GRANT SELECT ON public.washes TO anon, authenticated;

REVOKE ALL ON public.wash_services FROM PUBLIC;
GRANT SELECT ON public.wash_services TO anon, authenticated;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_indexes
    WHERE schemaname = 'public'
      AND indexname = 'wash_tickets_active_plate_per_wash'
  ) THEN
    RAISE EXCEPTION 'active plate uniqueness index missing';
  END IF;
END;
$$;
