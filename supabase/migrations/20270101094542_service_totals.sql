-- Review against the actual trigger inventory before rollout. The last BEFORE
-- INSERT trigger computes each catalogue line once from the source tariff.
SET LOCAL lock_timeout = '5s';
ALTER TABLE public.wash_services ADD COLUMN IF NOT EXISTS discount_percent numeric(5,2) NOT NULL DEFAULT 0
 CHECK (discount_percent BETWEEN 0 AND 100);
ALTER TABLE public.wash_tickets ADD COLUMN IF NOT EXISTS discount_percent numeric(5,2) NOT NULL DEFAULT 0
 CHECK (discount_percent BETWEEN 0 AND 100);
DO $$
BEGIN
 IF (SELECT count(DISTINCT tgfoid) FROM pg_trigger WHERE tgrelid='public.wash_tickets'::regclass
    AND tgenabled IN ('O','A') AND (tgtype & 7)=7 AND tgfoid IN
    ('public.guard_customer_booking()'::regprocedure,'public.add_customer_pickup_fee()'::regprocedure))<>2
 OR EXISTS(SELECT FROM pg_trigger WHERE tgrelid='public.wash_tickets'::regclass AND (tgtype & 7)=7
    AND tgname::text COLLATE "C">='zzzzzz_final_ticket_total') THEN
  RAISE EXCEPTION 'Verify booking, fee and final trigger order before rollout';
 END IF;
END $$;

-- Compatibility for the optional historical service_discount.sql trigger.
-- Walk-in owners already supply a final price. Never multiply it again.
CREATE OR REPLACE FUNCTION public.apply_service_discount_to_ticket()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
 NEW.discount_percent:=0;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.apply_service_discount_to_ticket() FROM PUBLIC,anon,authenticated;

CREATE FUNCTION beniyika_private.final_ticket_total() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE owns boolean; team boolean; permitted boolean; n text; names text[];
 base numeric; rate numeric; subtotal numeric:=0; catalogue numeric:=0; max_fee numeric:=0; fee numeric;
BEGIN
 IF auth.uid() IS NULL THEN RETURN NEW; END IF;
 SELECT w.owner_id=auth.uid(), w.owner_id=auth.uid() OR public.is_wash_staff(w.id),
   w.owner_id=auth.uid() OR (public.is_wash_staff(w.id) AND coalesce(w.staff_perms->>'can_discount','false')='true')
   INTO owns,team,permitted FROM public.washes w WHERE w.id=NEW.wash_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Unknown wash'; END IF;
 IF TG_OP='UPDATE' THEN
   IF NEW.price IS DISTINCT FROM OLD.price AND (NEW.price IS NULL OR NEW.price NOT BETWEEN 0 AND 9999999999.99
     OR round(NEW.price,2)<>NEW.price) THEN RAISE EXCEPTION 'Invalid final amount'; END IF;
   IF (NEW.price,NEW.service_price,NEW.pickup_fee,NEW.service_name,NEW.service_names,NEW.car_size,NEW.discount_percent)
     IS DISTINCT FROM (OLD.price,OLD.service_price,OLD.pickup_fee,OLD.service_name,OLD.service_names,OLD.car_size,OLD.discount_percent)
     AND permitted IS NOT TRUE THEN RAISE EXCEPTION 'Price edit denied' USING ERRCODE='42501'; END IF;
   RETURN NEW;
 END IF;
 IF team THEN
   IF NEW.price IS NULL OR NEW.price::text IN ('NaN','Infinity','-Infinity') OR NEW.price<0 OR round(NEW.price,2)<>NEW.price
     THEN RAISE EXCEPTION 'Invalid final amount'; END IF;
   NEW.discount_percent:=0;
   IF owns THEN RETURN NEW; END IF;
   IF NEW.car_size IS NULL OR NEW.car_size NOT IN ('sedan','suv','pickup')
       OR NEW.pickup_address IS NOT NULL OR coalesce(cardinality(NEW.service_names),0)>0
       OR NEW.status IS DISTINCT FROM 'waiting' OR NEW.payment_status IS DISTINCT FROM 'unpaid'
       OR NEW.payment_method IS NOT NULL THEN RAISE EXCEPTION 'Invalid staff intake' USING ERRCODE='42501'; END IF;
   -- A discount permission never grants the ability to create a paid or delivered row.
   IF permitted THEN RETURN NEW; END IF;
   names:=array[NEW.service_name];
 ELSE
   names:=NEW.service_names;
   IF NEW.status IS DISTINCT FROM 'booked' OR coalesce(cardinality(names),0)=0 THEN
     RAISE EXCEPTION 'Booking guard required'; END IF;
 END IF;
 FOREACH n IN ARRAY names LOOP
   SELECT coalesce(CASE NEW.car_size WHEN 'sedan' THEN s.price_sedan WHEN 'suv' THEN s.price_suv
      WHEN 'pickup' THEN s.price_pickup END,s.price),coalesce(s.discount_percent,0),coalesce(s.pickup_delivery_fee,0)
   INTO STRICT base,rate,fee FROM public.wash_services s WHERE s.wash_id=NEW.wash_id AND s.name=n;
   IF base IS NULL OR base NOT BETWEEN 0 AND 9999999999.99 OR rate NOT BETWEEN 0 AND 100
     OR fee NOT BETWEEN 0 AND 9999999999.99 THEN RAISE EXCEPTION 'Invalid tariff'; END IF;
   catalogue:=catalogue+round(base,2);
   subtotal:=subtotal+round(round(base,2)*(100-round(rate,2))/100,2);
   IF NEW.pickup_address IS NOT NULL THEN max_fee:=greatest(max_fee,round(fee,2)); END IF;
 END LOOP;
 IF team AND NEW.price IS DISTINCT FROM subtotal THEN
   RAISE EXCEPTION 'Price edit denied' USING ERRCODE='42501';
 END IF;
 NEW.discount_percent:=CASE WHEN cardinality(names)=1 THEN rate
   ELSE coalesce(round((catalogue-subtotal)*100/nullif(catalogue,0),2),0) END;
 NEW.service_price:=subtotal; NEW.pickup_fee:=max_fee; NEW.price:=subtotal+max_fee;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION beniyika_private.final_ticket_total() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER zzzzzz_final_ticket_total BEFORE INSERT OR UPDATE ON public.wash_tickets
 FOR EACH ROW EXECUTE FUNCTION beniyika_private.final_ticket_total();
