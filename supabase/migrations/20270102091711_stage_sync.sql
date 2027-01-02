-- Serialize on the same row as advance_ticket_status. Never replay payment,
-- handoff, cancellation, or schedule changes from this endpoint.
CREATE FUNCTION public.sync_owner_stage(p_wash uuid,p_ticket uuid,p_target text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE actual text;
BEGIN
 IF p_target IS NULL OR p_target NOT IN ('washing','ready') THEN RAISE EXCEPTION 'Invalid stage'; END IF;
 IF NOT EXISTS(SELECT FROM public.washes w WHERE w.id=p_wash AND w.owner_id=auth.uid()
   AND coalesce(w.is_active,true) AND ((w.subscription_status='active' AND (w.paid_subscription_ends_at IS NULL OR w.paid_subscription_ends_at>now()))
   OR (w.subscription_status='trial' AND w.trial_ends_at>now()))) THEN
   RAISE EXCEPTION 'Owner or subscription unavailable' USING ERRCODE='42501'; END IF;
 SELECT status INTO actual FROM public.wash_tickets WHERE id=p_ticket AND wash_id=p_wash FOR UPDATE;
 IF NOT FOUND THEN RETURN 'conflict'; END IF;
 IF actual=p_target OR (actual='ready' AND p_target='washing') THEN RETURN 'ok'; END IF;
 IF NOT ((actual='waiting' AND p_target='washing') OR (actual='washing' AND p_target='ready')) THEN RETURN 'conflict'; END IF;
 PERFORM public.advance_ticket_status(p_ticket,p_target,NULL);
 RETURN 'ok';
END $$;
REVOKE ALL ON FUNCTION public.sync_owner_stage(uuid,uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.sync_owner_stage(uuid,uuid,text) TO authenticated;
