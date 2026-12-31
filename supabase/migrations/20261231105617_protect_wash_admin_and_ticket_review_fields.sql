-- Applied to production 2026-12-31; do not run old sql/ files.
SET LOCAL lock_timeout = '5s';
-- Protect server-managed wash fields without breaking legitimate expiry or reviews.
CREATE OR REPLACE FUNCTION public.protect_wash_admin_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $function$
BEGIN
  -- Trusted internal functions (e.g. submit_ticket_review) and server roles
  -- must continue to update aggregate ratings.
  IF current_user NOT IN ('anon', 'authenticated') THEN
    RETURN NEW;
  END IF;
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Authentication required';
  END IF;
  IF public.is_admin() THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF public.my_role() IS DISTINCT FROM 'owner'
       OR NEW.owner_id IS DISTINCT FROM auth.uid() THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Only an owner can create their own wash';
    END IF;
    NEW.subscription_status := 'trial';
    NEW.subscription_plan := 'trial';
    NEW.trial_ends_at := statement_timestamp() + interval '7 days';
    NEW.is_active := true;
    NEW.rating := 5.00;
    NEW.rating_count := 0;
    NEW.created_at := statement_timestamp();
    RETURN NEW;
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.owner_id IS DISTINCT FROM OLD.owner_id
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
     OR NEW.subscription_plan IS DISTINCT FROM OLD.subscription_plan
     OR NEW.trial_ends_at IS DISTINCT FROM OLD.trial_ends_at
     OR NEW.rating IS DISTINCT FROM OLD.rating
     OR NEW.rating_count IS DISTINCT FROM OLD.rating_count THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Server-managed wash fields cannot be edited';
  END IF;

  IF NEW.subscription_status IS DISTINCT FROM OLD.subscription_status
     OR NEW.is_active IS DISTINCT FROM OLD.is_active THEN
    -- Preserve the application's existing expiry flow, but enforce the
    -- actual server clock and allow only the one-way expired transition.
    IF OLD.owner_id = auth.uid()
       AND OLD.subscription_status = 'trial'
       AND OLD.trial_ends_at IS NOT NULL
       AND OLD.trial_ends_at <= statement_timestamp()
       AND NEW.subscription_status = 'expired'
       AND NEW.is_active IS FALSE THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Only an admin can change a wash subscription';
  END IF;
  RETURN NEW;
END;
$function$;

-- Disallow direct writes to review content; the existing token-authorized
-- review RPCs run as trusted SECURITY DEFINER functions.
CREATE OR REPLACE FUNCTION public.protect_ticket_review_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $function$
BEGIN
  IF current_user NOT IN ('anon', 'authenticated') THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    IF NEW.rating IS NOT NULL OR NEW.review_note IS NOT NULL THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Use the review endpoint';
    END IF;
  ELSIF NEW.rating IS DISTINCT FROM OLD.rating
     OR NEW.review_note IS DISTINCT FROM OLD.review_note THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Use the review endpoint';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE TRIGGER zz_protect_ticket_review_fields
BEFORE INSERT OR UPDATE ON public.wash_tickets
FOR EACH ROW EXECUTE FUNCTION public.protect_ticket_review_fields();

REVOKE EXECUTE ON FUNCTION public.protect_wash_admin_fields() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.protect_ticket_review_fields() FROM PUBLIC, anon, authenticated;
