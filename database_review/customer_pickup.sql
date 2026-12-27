-- Review before applying. PostgreSQL runs BEFORE INSERT triggers in
-- alphabetical order; this trigger must run after the existing server-side
-- ticket-price trigger so it can add the service's configured pickup fee.

ALTER TABLE public.wash_tickets
  ADD COLUMN IF NOT EXISTS pickup_address text,
  ADD COLUMN IF NOT EXISTS pickup_fee numeric(12, 2) NOT NULL DEFAULT 0;

CREATE OR REPLACE FUNCTION public.add_customer_pickup_fee()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  service_pickup_fee numeric(12, 2);
BEGIN
  NEW.pickup_address := NULLIF(btrim(NEW.pickup_address), '');
  NEW.pickup_fee := 0;

  IF NEW.pickup_address IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT COALESCE(service.pickup_delivery_fee, 0)
  INTO service_pickup_fee
  FROM public.wash_services AS service
  WHERE service.wash_id = NEW.wash_id
    AND service.name = NEW.service_name
  LIMIT 1;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'A valid wash service is required for customer pickup.';
  END IF;

  IF service_pickup_fee < 0 THEN
    RAISE EXCEPTION 'Pickup and delivery fees cannot be negative.';
  END IF;

  NEW.pickup_fee := service_pickup_fee;
  NEW.price := COALESCE(NEW.price, 0) + service_pickup_fee;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS zzzzzz_add_customer_pickup_fee
  ON public.wash_tickets;

CREATE TRIGGER zzzzzz_add_customer_pickup_fee
BEFORE INSERT ON public.wash_tickets
FOR EACH ROW
EXECUTE FUNCTION public.add_customer_pickup_fee();
