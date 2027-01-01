-- Candidate after service_totals. Existing payment records are left untouched.
SET LOCAL lock_timeout = '5s';
ALTER TABLE public.wash_tickets
  ALTER COLUMN payment_status SET DEFAULT 'unpaid',
  ALTER COLUMN payment_method SET DEFAULT NULL;

-- Only a settlement of a previously delivered credit sale reduces the balance.
-- A separate cash/card visit on the same plate must never settle old debt.
CREATE OR REPLACE FUNCTION public.apply_debt_payment()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE affected integer;
BEGIN
  IF OLD.status = 'delivered' AND NEW.status = 'delivered'
     AND OLD.payment_method = 'debt' AND OLD.payment_status = 'unpaid'
     AND NEW.payment_status = 'paid' AND NEW.payment_method IN ('cash','card')
     AND OLD.debt_collected_at IS NULL AND NEW.debt_collected_at IS NOT NULL THEN
    UPDATE public.vehicles SET total_debt = greatest(total_debt - OLD.price, 0),
      updated_at = statement_timestamp()
    WHERE wash_id = OLD.wash_id AND
      upper(regexp_replace(plate_number,'[[:space:]-]','','g')) =
      upper(regexp_replace(OLD.plate_number,'[[:space:]-]','','g'));
    GET DIAGNOSTICS affected = ROW_COUNT;
    IF affected > 1 THEN RAISE EXCEPTION 'Ambiguous plate'; END IF;
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.apply_debt_payment() FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE TRIGGER apply_debt_payment AFTER UPDATE ON public.wash_tickets
FOR EACH ROW EXECUTE FUNCTION public.apply_debt_payment();

-- Stage and payment updates on delivery go through advance_ticket_status.
-- Keep the owner's separate settlement path, already validated by cash_guard.
CREATE FUNCTION beniyika_private.guard_intake_state()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
BEGIN
  IF current_user NOT IN ('authenticated','anon') THEN RETURN NEW; END IF;
  IF TG_OP='INSERT' THEN
    IF NEW.status NOT IN ('waiting','booked') OR NEW.payment_status IS DISTINCT FROM 'unpaid'
       OR NEW.payment_method IS NOT NULL OR NEW.completed_at IS NOT NULL THEN
      RAISE EXCEPTION 'Invalid intake payment state' USING ERRCODE='42501';
    END IF;
  ELSIF OLD.status='delivered' THEN
    IF (NEW.plate_number,NEW.vehicle_id,NEW.customer_id,NEW.created_at)
       IS DISTINCT FROM (OLD.plate_number,OLD.vehicle_id,OLD.customer_id,OLD.created_at) THEN
      RAISE EXCEPTION 'Closed ticket identity is fixed' USING ERRCODE='42501';
    END IF;
  ELSIF NEW.status='delivered' OR (NEW.payment_status,NEW.payment_method,NEW.completed_at)
       IS DISTINCT FROM (OLD.payment_status,OLD.payment_method,OLD.completed_at) THEN
    RAISE EXCEPTION 'Use the delivery action' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION beniyika_private.guard_intake_state() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER zz_intake_payment_state BEFORE INSERT OR UPDATE ON public.wash_tickets
FOR EACH ROW EXECUTE FUNCTION beniyika_private.guard_intake_state();
