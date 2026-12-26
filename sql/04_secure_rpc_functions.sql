-- Phase 4: replace tracking-ticket RPCs with token-bound versions.
-- Existing bodies are intentionally not copied here: this migration removes
-- the vulnerable public signatures and establishes narrower replacement APIs.

DROP FUNCTION IF EXISTS public.submit_ticket_inquiry(uuid, text);
DROP FUNCTION IF EXISTS public.submit_ticket_review(uuid, integer, text);

CREATE OR REPLACE FUNCTION public.submit_ticket_inquiry(
  p_ticket_id uuid,
  p_message text,
  p_track_token text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
BEGIN
  IF p_track_token IS NULL OR btrim(p_track_token) = '' THEN
    RAISE EXCEPTION 'tracking token required';
  END IF;
  IF p_message IS NULL OR btrim(p_message) = '' THEN
    RAISE EXCEPTION 'message required';
  END IF;

  UPDATE public.wash_tickets
  SET customer_inquiry = btrim(p_message),
      inquiry_unread = true
  WHERE id = p_ticket_id
    AND track_token = p_track_token;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ticket not found';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.submit_ticket_review(
  p_ticket_id uuid,
  p_rating integer,
  p_note text,
  p_track_token text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
BEGIN
  IF p_track_token IS NULL OR btrim(p_track_token) = '' THEN
    RAISE EXCEPTION 'tracking token required';
  END IF;
  IF p_rating IS NULL OR p_rating NOT BETWEEN 1 AND 5 THEN
    RAISE EXCEPTION 'rating must be between 1 and 5';
  END IF;

  UPDATE public.wash_tickets
  SET rating = p_rating,
      review_note = NULLIF(btrim(p_note), ''),
      review_unread = true
  WHERE id = p_ticket_id
    AND track_token = p_track_token;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'ticket not found';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_ticket_by_track_token(p_track_token text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
DECLARE
  result jsonb;
BEGIN
  IF p_track_token IS NULL OR btrim(p_track_token) = '' THEN
    RETURN NULL;
  END IF;

  SELECT to_jsonb(t)
  INTO result
  FROM public.wash_tickets t
  WHERE t.track_token = p_track_token
  LIMIT 1;

  RETURN result;
END;
$$;

REVOKE ALL ON FUNCTION public.submit_ticket_inquiry(uuid, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.submit_ticket_review(uuid, integer, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_ticket_by_track_token(text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.submit_ticket_inquiry(uuid, text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.submit_ticket_review(uuid, integer, text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_ticket_by_track_token(text) TO anon, authenticated;

