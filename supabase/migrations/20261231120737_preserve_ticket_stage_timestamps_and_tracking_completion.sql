-- Preserve the token-only public projection and add the actual delivery time.
CREATE OR REPLACE FUNCTION public.get_ticket_by_track_token(p_track_token text)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
  SELECT jsonb_build_object(
    'id', id, 'wash_id', wash_id, 'track_token', track_token,
    'plate_number', plate_number, 'car_info', car_info,
    'service_name', service_name, 'service_names', service_names,
    'status', status, 'rating', rating,
    'created_at', created_at, 'started_at', started_at, 'ready_at', ready_at,
    'completed_at', completed_at
  ) FROM public.wash_tickets WHERE track_token::text = p_track_token;
$function$;

-- Repeated requests must never reset the stage clock or repeat payment.
-- Retain existing owner/staff scope and internal business logic.
CREATE OR REPLACE FUNCTION public.advance_ticket_status(
  p_ticket_id uuid, p_new_status text, p_payment_method text DEFAULT 'cash'::text
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
  t public.wash_tickets;
BEGIN
  SELECT * INTO t FROM public.wash_tickets WHERE id = p_ticket_id FOR UPDATE;
  IF NOT FOUND OR NOT (
    EXISTS (SELECT 1 FROM public.washes w WHERE w.id = t.wash_id AND w.owner_id = auth.uid())
    OR EXISTS (SELECT 1 FROM public.wash_staff s WHERE s.wash_id = t.wash_id AND s.staff_id = auth.uid())
  ) THEN RAISE EXCEPTION 'not allowed'; END IF;
  IF t.status IN ('delivered', 'cancelled') THEN RAISE EXCEPTION 'ticket closed'; END IF;
  IF t.status = p_new_status THEN RETURN; END IF;
  IF p_new_status IS NULL OR p_new_status NOT IN ('waiting','washing','ready','cancelled','delivered') THEN
    RAISE EXCEPTION 'invalid ticket status';
  END IF;
  IF (t.status IN ('washing','ready') AND p_new_status = 'waiting')
      OR (t.status = 'ready' AND p_new_status = 'washing') THEN
    RAISE EXCEPTION 'ticket has already advanced';
  END IF;
  IF p_new_status = 'delivered' AND (p_payment_method IS NULL OR
     p_payment_method NOT IN ('cash','card','debt','free_loyalty')) THEN
    RAISE EXCEPTION 'invalid payment method';
  END IF;
  PERFORM public.advance_ticket_status_internal(p_ticket_id, p_new_status, p_payment_method);
END
$function$;

REVOKE EXECUTE ON FUNCTION public.advance_ticket_status(uuid,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.advance_ticket_status(uuid,text,text) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.get_ticket_by_track_token(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_ticket_by_track_token(text) TO anon, authenticated;
