-- Add the private dashboard endpoint before revoking direct column reads.
-- It never returns owner/staff PINs and checks ownership/membership server-side.
CREATE OR REPLACE FUNCTION public.get_owner_wash_dashboard(p_wash_id uuid DEFAULT NULL)
RETURNS TABLE (
  id uuid, name text, address text, city text, phone text, owner_id uuid,
  logo_url text, latitude double precision, longitude double precision,
  is_open boolean, is_busy boolean, staff_perms jsonb, subscription_plan text,
  subscription_status text, trial_ends_at timestamptz, loyalty_offer text,
  loyalty_target integer, custom_debt_msg text, custom_ready_msg text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT w.id, w.name, w.address, w.city, w.phone, w.owner_id,
    w.logo_url, w.latitude, w.longitude, w.is_open, w.is_busy,
    w.staff_perms, w.subscription_plan, w.subscription_status,
    w.trial_ends_at, w.loyalty_offer, w.loyalty_target, w.custom_debt_msg,
    w.custom_ready_msg
  FROM public.washes w
  WHERE (SELECT auth.uid()) IS NOT NULL
    AND (
      (p_wash_id IS NULL AND w.owner_id = (SELECT auth.uid()))
      OR (p_wash_id = w.id AND
        (w.owner_id = (SELECT auth.uid()) OR public.is_wash_staff(w.id)))
    );
$function$;
REVOKE ALL ON FUNCTION public.get_owner_wash_dashboard(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_owner_wash_dashboard(uuid) TO authenticated;
