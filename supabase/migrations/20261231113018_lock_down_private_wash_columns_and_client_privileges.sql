-- Final privacy lockdown. Apply only after the RPC-based frontend is deployed.
SET LOCAL lock_timeout = '5s';

-- Keep authorization helpers out of the exposed API schema.
CREATE SCHEMA IF NOT EXISTS beniyika_private;
REVOKE ALL ON SCHEMA beniyika_private FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA beniyika_private TO authenticated;

CREATE OR REPLACE FUNCTION beniyika_private.can_delete_wash_ticket(p_wash_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $function$
  SELECT (SELECT auth.uid()) IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.washes w
    WHERE w.id=p_wash_id AND (
      w.owner_id=(SELECT auth.uid()) OR (SELECT public.is_admin())
      OR (public.is_wash_staff(w.id) AND coalesce(w.staff_perms->>'can_delete','false')='true')
    )
  );
$function$;
REVOKE ALL ON FUNCTION beniyika_private.can_delete_wash_ticket(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION beniyika_private.can_delete_wash_ticket(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION beniyika_private.can_manage_wash_logo(p_path text)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $function$
  SELECT (SELECT auth.uid()) IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.washes w
    WHERE w.id::text=split_part(p_path,'/',1)
      AND (w.owner_id=(SELECT auth.uid()) OR (SELECT public.is_admin()))
  );
$function$;
REVOKE ALL ON FUNCTION beniyika_private.can_manage_wash_logo(text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION beniyika_private.can_manage_wash_logo(text) TO authenticated;

-- Remove policy dependencies on the newly private columns. The effective
-- owner/admin delete restrictions remain, and staff deletion still requires permission.
ALTER POLICY t_delete_permission ON public.wash_tickets
TO authenticated USING (beniyika_private.can_delete_wash_ticket(wash_id));
ALTER POLICY w_delete_admin_only ON public.washes TO authenticated USING ((SELECT public.is_admin()));
DROP POLICY IF EXISTS "Allow owner to delete their wash" ON public.washes;
-- All non-team bookings now receive their authenticated customer identity and
-- booked/unpaid state from the guard trigger; the broad insert policy is redundant.
DROP POLICY IF EXISTS wash_tickets_public_insert ON public.wash_tickets;

-- Logo uploads/updates/deletes use a safe path check instead of a public
-- owner_id column. Keep the existing public SELECT policy for display.
DROP POLICY IF EXISTS "Owner updates logo" ON storage.objects;
DROP POLICY IF EXISTS "Owner uploads logo" ON storage.objects;
DROP POLICY IF EXISTS "Wash owner/admin update logos" ON storage.objects;
DROP POLICY IF EXISTS "Wash owner/admin upload logos" ON storage.objects;
CREATE POLICY "Wash team upload logos" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (bucket_id='wash-logos' AND beniyika_private.can_manage_wash_logo(name));
CREATE POLICY "Wash team update logos" ON storage.objects
  FOR UPDATE TO authenticated
  USING (bucket_id='wash-logos' AND beniyika_private.can_manage_wash_logo(name))
  WITH CHECK (bucket_id='wash-logos' AND beniyika_private.can_manage_wash_logo(name));
CREATE POLICY "Wash team delete logos" ON storage.objects
  FOR DELETE TO authenticated
  USING (bucket_id='wash-logos' AND beniyika_private.can_manage_wash_logo(name));

-- Only intentionally public store/profile display columns remain directly readable.
-- All dashboard settings, billing details, identity, and PIN reads are RPC-only.
REVOKE SELECT ON TABLE public.washes FROM PUBLIC, anon, authenticated;
REVOKE SELECT (owner_id,created_at,owner_pin,staff_pin,staff_perms,subscription_plan,
  subscription_status,trial_ends_at,custom_ready_msg,custom_debt_msg)
ON public.washes FROM PUBLIC, anon, authenticated;
GRANT SELECT (id,name,address,city,phone,logo_url,is_open,is_busy,rating,rating_count,
  loyalty_offer,loyalty_target,latitude,longitude,lat,lng,working_hours,is_active)
ON public.washes TO anon,authenticated;

-- No anonymous direct data mutations; public tracking writes use the token RPCs.
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER, MAINTAIN
ON TABLE public.profiles,public.washes,public.wash_staff,public.wash_services,
public.vehicles,public.wash_tickets,public.expenses,public.customer_favorites,
public.wash_offers,public.daily_closings,public.wash_complaints
FROM PUBLIC,anon;
REVOKE SELECT ON TABLE public.profiles,public.wash_staff,public.vehicles,
public.wash_tickets,public.expenses,public.customer_favorites,public.daily_closings,
public.wash_complaints FROM PUBLIC,anon;
REVOKE TRUNCATE, REFERENCES, TRIGGER, MAINTAIN
ON TABLE public.profiles,public.washes,public.wash_staff,public.wash_services,
public.vehicles,public.wash_tickets,public.expenses,public.customer_favorites,
public.wash_offers,public.daily_closings,public.wash_complaints
FROM authenticated;

-- Trigger-only functions are not public RPCs; preserve their existing triggers.
ALTER FUNCTION public.block_role_change() SET search_path = '';
REVOKE EXECUTE ON FUNCTION public.apply_debt_payment(),
public.apply_service_discount_to_ticket(),public.block_role_change(),
public.guard_profile_role(),public.handle_new_user(),public.require_wash_subscription()
FROM PUBLIC,anon,authenticated;
-- Signed-out clients do not need these authorization predicates. Authenticated
-- RLS policies and security-definer RPCs may continue to use them.
REVOKE EXECUTE ON FUNCTION public.is_admin(),public.is_wash_owner(uuid),
public.is_wash_staff(uuid),public.my_role() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.is_admin(),public.is_wash_owner(uuid),
public.is_wash_staff(uuid),public.my_role() TO authenticated;
-- Retire the unused legacy RPC aliases without dropping their definitions.
REVOKE EXECUTE ON FUNCTION public.get_ticket_by_token(text),
public.submit_inquiry_by_token(text,text),public.submit_review_by_token(text,integer,text)
FROM PUBLIC,anon,authenticated;
