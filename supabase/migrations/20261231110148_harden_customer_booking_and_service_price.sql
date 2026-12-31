-- Applied to production 2026-12-31; do not run old sql/ files.
SET LOCAL lock_timeout = '5s';
-- Authoritative booking price and ownership; preserve team walk-in behavior.
CREATE OR REPLACE FUNCTION public.guard_customer_booking()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_names text[] := coalesce(nullif(NEW.service_names, '{}'::text[]), array[NEW.service_name]);
  v_name text;
  v_price numeric;
  v_total numeric := 0;
BEGIN
  IF auth.uid() IS NULL
     OR public.is_wash_owner(NEW.wash_id)
     OR public.is_wash_staff(NEW.wash_id) THEN
    RETURN NEW;
  END IF;

  IF NEW.customer_id IS NOT NULL AND NEW.customer_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Booking must belong to the current customer';
  END IF;
  NEW.customer_id := auth.uid();
  NEW.plate_number := upper(btrim(NEW.plate_number));
  IF coalesce(NEW.plate_number, '') = '' THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Plate number required';
  END IF;
  IF NEW.car_size IS NULL OR NEW.car_size NOT IN ('sedan', 'suv', 'pickup') THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid car size';
  END IF;
  IF NEW.scheduled_time IS NULL OR NEW.scheduled_time <= statement_timestamp() THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Choose a future appointment time';
  END IF;
  IF coalesce(cardinality(v_names), 0) = 0
     OR EXISTS (SELECT 1 FROM unnest(v_names) AS s(name) WHERE s.name IS NULL OR btrim(s.name) = '')
     OR (SELECT count(DISTINCT s.name) FROM unnest(v_names) AS s(name)) <> cardinality(v_names) THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Select distinct valid services';
  END IF;

  FOREACH v_name IN ARRAY v_names LOOP
    BEGIN
      SELECT coalesce(CASE NEW.car_size
        WHEN 'sedan' THEN s.price_sedan
        WHEN 'suv' THEN s.price_suv
        WHEN 'pickup' THEN s.price_pickup END, s.price)
      INTO STRICT v_price
      FROM public.wash_services s
      WHERE s.wash_id = NEW.wash_id AND s.name = v_name;
    EXCEPTION WHEN no_data_found OR too_many_rows THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Service missing or ambiguous';
    END;
    IF v_price IS NULL OR v_price < 0 OR v_price::text IN ('NaN', 'Infinity', '-Infinity') THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid service price';
    END IF;
    v_total := v_total + v_price;
  END LOOP;

  NEW.pickup_address := nullif(btrim(NEW.pickup_address), '');
  IF NEW.pickup_address IS NULL THEN
    NEW.pickup_lat := NULL;
    NEW.pickup_lng := NULL;
    NEW.pickup_end_time := NULL;
  ELSE
    IF NEW.pickup_end_time IS NOT NULL AND NEW.pickup_end_time <= NEW.scheduled_time THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid pickup time window';
    END IF;
    IF (NEW.pickup_lat IS NULL) <> (NEW.pickup_lng IS NULL)
       OR (NEW.pickup_lat IS NOT NULL AND NOT (NEW.pickup_lat BETWEEN -90 AND 90))
       OR (NEW.pickup_lng IS NOT NULL AND NOT (NEW.pickup_lng BETWEEN -180 AND 180)) THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid pickup coordinates';
    END IF;
  END IF;

  NEW.service_names := v_names;
  NEW.service_name := array_to_string(v_names, ' + ');
  NEW.price := v_total;
  NEW.service_price := v_total;
  NEW.status := 'booked';
  NEW.is_appointment := true;
  NEW.payment_status := 'unpaid';
  NEW.payment_method := NULL;
  NEW.created_at := statement_timestamp();
  NEW.completed_at := NULL;
  NEW.rating := NULL;
  NEW.review_note := NULL;
  NEW.customer_inquiry := NULL;
  NEW.inquiry_unread := false;
  NEW.review_unread := false;
  NEW.is_closed_day := false;
  NEW.started_at := NULL;
  NEW.ready_at := NULL;
  NEW.vehicle_id := NULL;
  NEW.created_by := NULL;
  NEW.track_token := gen_random_uuid();
  RETURN NEW;
END;
$function$;

-- This trigger runs after the existing discount calculation. Store the
-- authoritative service subtotal before adding the highest pickup fee once.
CREATE OR REPLACE FUNCTION public.add_customer_pickup_fee()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $function$
DECLARE
  v_names text[] := coalesce(nullif(NEW.service_names, '{}'::text[]), array[NEW.service_name]);
  v_name text;
  v_fee numeric;
  v_max numeric := 0;
BEGIN
  IF NEW.price IS NULL OR NEW.price < 0 OR NEW.price::text IN ('NaN', 'Infinity', '-Infinity') THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid ticket price';
  END IF;
  NEW.service_price := NEW.price;
  NEW.pickup_address := nullif(btrim(NEW.pickup_address), '');
  NEW.pickup_fee := 0;
  IF NEW.pickup_address IS NULL THEN
    RETURN NEW;
  END IF;
  FOREACH v_name IN ARRAY v_names LOOP
    BEGIN
      SELECT coalesce(s.pickup_delivery_fee, 0) INTO STRICT v_fee
      FROM public.wash_services s
      WHERE s.wash_id = NEW.wash_id AND s.name = v_name;
    EXCEPTION WHEN no_data_found OR too_many_rows THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Pickup service missing or ambiguous';
    END;
    IF v_fee IS NULL OR v_fee < 0 OR v_fee::text IN ('NaN', 'Infinity', '-Infinity') THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid pickup service fee';
    END IF;
    v_max := greatest(v_max, v_fee);
  END LOOP;
  NEW.pickup_fee := v_max;
  NEW.price := NEW.service_price + v_max;
  RETURN NEW;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.guard_customer_booking() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.add_customer_pickup_fee() FROM PUBLIC, anon, authenticated;
