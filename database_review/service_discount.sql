-- Review proposal only. This file has not been executed.
--
-- Check the existing ticket triggers before applying this migration. PostgreSQL
-- orders BEFORE triggers of the same event alphabetically by trigger name.
SELECT
  trigger_name,
  event_manipulation,
  action_timing
FROM information_schema.triggers
WHERE event_object_schema = 'public'
  AND event_object_table = 'wash_tickets'
ORDER BY trigger_name;

ALTER TABLE public.wash_services
  ADD COLUMN IF NOT EXISTS discount_percent numeric(5, 2) NOT NULL DEFAULT 0
  CHECK (discount_percent >= 0 AND discount_percent <= 100);

ALTER TABLE public.wash_tickets
  ADD COLUMN IF NOT EXISTS discount_percent numeric(5, 2) NOT NULL DEFAULT 0
  CHECK (discount_percent >= 0 AND discount_percent <= 100);

CREATE OR REPLACE FUNCTION public.apply_service_discount_to_ticket()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  service_discount numeric(5, 2);
BEGIN
  IF NEW.service_name IS NULL THEN
    NEW.discount_percent := 0;
    RETURN NEW;
  END IF;

  SELECT COALESCE(discount_percent, 0)
  INTO service_discount
  FROM public.wash_services
  WHERE wash_id = NEW.wash_id
    AND name = NEW.service_name
  LIMIT 1;

  IF NOT FOUND THEN
    NEW.discount_percent := 0;
    RETURN NEW;
  END IF;

  NEW.discount_percent := service_discount;
  NEW.price := ROUND(
    COALESCE(NEW.price, 0) * (100 - service_discount) / 100,
    2
  );
  RETURN NEW;
END;
$$;

-- This trigger must run after the existing trigger that calculates the base
-- service price. If adopting the pickup-fee proposal, keep its fee trigger
-- alphabetically after this trigger so the discount applies to service price,
-- not to the delivery fee. Verify/adjust names before applying.
CREATE TRIGGER zzzz_apply_service_discount
BEFORE INSERT ON public.wash_tickets
FOR EACH ROW
EXECUTE FUNCTION public.apply_service_discount_to_ticket();
