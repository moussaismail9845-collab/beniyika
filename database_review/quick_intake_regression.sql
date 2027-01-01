-- After the disposable workflow fixture only. This is not a production script.
BEGIN;
ALTER TABLE public.vehicles ADD COLUMN id uuid DEFAULT gen_random_uuid(),ADD COLUMN updated_at timestamptz DEFAULT now();
-- Match legacy defaults, including the value that used to reject staff walk-ins.
ALTER TABLE public.wash_tickets ALTER COLUMN payment_status SET DEFAULT 'paid',
 ALTER COLUMN payment_method SET DEFAULT 'cash';
CREATE OR REPLACE FUNCTION public.is_wash_staff(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT auth.uid()='00000000-0000-0000-0000-000000000005' AND $1='00000000-0000-0000-0000-000000000011' $$;
-- Include the historical BEFORE trigger to catch double application.
\ir service_discount.sql
\ir ../supabase/migrations/20270101010000_quick_intake.sql
\ir ../supabase/migrations/20270101011000_service_totals.sql
\ir ../supabase/migrations/20270101012000_walk_in_and_debt.sql
UPDATE public.wash_services SET discount_percent=20 WHERE name='Basic';
INSERT INTO public.wash_services(wash_id,name,price,discount_percent,pickup_delivery_fee)
 VALUES('00000000-0000-0000-0000-000000000011','Wax',10.05,50,15);
INSERT INTO public.vehicles(wash_id,plate_number,customer_name,total_debt,customer_phone)
 VALUES('00000000-0000-0000-0000-000000000011','34 ABC-123','Ada',50,'0512345'),
 ('00000000-0000-0000-0000-000000000013','34 ABC-123','Other',51,'0500000');
INSERT INTO public.vehicles(wash_id,plate_number,customer_name)
 SELECT '00000000-0000-0000-0000-000000000011','06 '||i,'Synthetic '||i FROM generate_series(1,20000)i;
INSERT INTO public.wash_tickets(wash_id,status,plate_number,service_name,car_size,price,completed_at)
 VALUES('00000000-0000-0000-0000-000000000011','delivered','34ABC123','Basic','suv',1,now()-interval '2 days');
INSERT INTO public.wash_tickets(wash_id,status,plate_number,service_name,car_size,price,started_at,ready_at,completed_at)
 SELECT '00000000-0000-0000-0000-000000000011','delivered','TT'||d,'Basic','sedan',80,
 now()-interval '1 day',now()-interval '1 day'+make_interval(mins=>d),now() FROM unnest(array[12,18,50]) d;
INSERT INTO public.wash_tickets(wash_id,status,plate_number,service_name,car_size,price,started_at)
 VALUES('00000000-0000-0000-0000-000000000011','washing','34ETA123','Basic','sedan',80,now());
ANALYZE public.vehicles;
GRANT SELECT ON public.vehicles TO authenticated;
CREATE POLICY fixture_vehicles ON public.vehicles FOR SELECT TO authenticated USING (true);
EXPLAIN (ANALYZE, COSTS OFF) SELECT plate_number FROM public.vehicles
 WHERE wash_id='00000000-0000-0000-0000-000000000011' AND upper(regexp_replace(plate_number,'[[:space:]-]','','g')) LIKE '34A%'
 ORDER BY updated_at DESC,id LIMIT 4;
SET ROLE authenticated;
DO $$
DECLARE w uuid:='00000000-0000-0000-0000-000000000011'; v jsonb; t public.wash_tickets; uid text:='00000000-0000-0000-0000-00000000000';
BEGIN
 PERFORM set_config('request.jwt.claim.sub',uid||'2',true);
 IF (public.lookup_vehicle(w,'34ETA123')->>'estimated_ready_at')::timestamptz IS DISTINCT FROM now()+interval '18 minutes' THEN RAISE EXCEPTION 'ETA'; END IF;
 IF public.lookup_vehicle(w,'34 a')->'suggestions' IS DISTINCT FROM '["34 ABC-123"]'::jsonb THEN RAISE EXCEPTION 'prefix scope'; END IF;
 IF jsonb_array_length(public.vehicle_visits(w,'34 ABC-123',0))<>1 THEN RAISE EXCEPTION 'history'; END IF;
 v:=public.lookup_vehicle(w,'34abc123')->'vehicle';
 IF (v->>'last_service',v->>'last_size',v->>'customer_name') IS DISTINCT FROM ('Basic'::text,'suv'::text,'Ada'::text)
   OR v?'price' THEN RAISE EXCEPTION 'wrong return details %',v; END IF;
 IF jsonb_array_length(public.vehicle_directory(w,'',0))<>31 OR
    jsonb_array_length(public.vehicle_directory(w,'05 123',0))<>1 OR
    jsonb_array_length(public.vehicle_directory(w,'ada',0))<>1 THEN RAISE EXCEPTION 'directory'; END IF;
 INSERT INTO public.wash_tickets(wash_id,status,plate_number,service_name,car_size,price)
 VALUES(w,'waiting','34ABC123','Basic','suv',96) RETURNING * INTO t;
 IF t.payment_status IS DISTINCT FROM 'unpaid' OR t.payment_method IS NOT NULL THEN RAISE EXCEPTION 'walk-in defaults'; END IF;
 BEGIN
   UPDATE public.wash_tickets SET status='delivered',payment_status='paid',payment_method='cash' WHERE id=t.id;
   RAISE EXCEPTION 'direct delivery';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF t.price<>96 THEN RAISE EXCEPTION 'double discount'; END IF;
 PERFORM set_config('request.jwt.claim.sub',uid||'5',true);
 IF EXISTS(SELECT FROM public.vehicles WHERE wash_id=w) THEN RAISE EXCEPTION 'unredacted staff read'; END IF;
 IF public.lookup_vehicle(w,'34ABC123')#>>'{vehicle,total_debt}' IS NOT NULL THEN RAISE EXCEPTION 'staff debt'; END IF;
 BEGIN PERFORM public.vehicle_directory(w,'',0); RAISE EXCEPTION 'staff directory'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE public.wash_tickets SET price=5 WHERE id=t.id; RAISE EXCEPTION 'staff update'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO public.wash_tickets(wash_id,status,plate_number,service_name,car_size,price)
 VALUES(w,'waiting','34BAD123','Basic','suv',95); RAISE EXCEPTION 'staff override'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 INSERT INTO public.wash_tickets(wash_id,status,plate_number,service_name,car_size,price)
 VALUES(w,'waiting','34STA123','Basic','suv',96);
 PERFORM set_config('request.jwt.claim.sub',uid||'2',true);
 UPDATE public.washes SET staff_perms='{"can_discount":true}' WHERE id=w;
 PERFORM set_config('request.jwt.claim.sub',uid||'5',true);
 INSERT INTO public.wash_tickets(wash_id,status,plate_number,service_name,car_size,price)
 VALUES(w,'waiting','34OK123','Basic','suv',75);
 BEGIN INSERT INTO public.wash_tickets(wash_id,status,plate_number,service_name,car_size,price,payment_method,payment_status)
 VALUES(w,'delivered','34NO123','Basic','suv',75,'cash','paid'); RAISE EXCEPTION 'staff paid insert'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claim.sub',uid||'4',true);
 IF public.booking_by_link(w)->>'id' IS DISTINCT FROM w::text OR public.booking_by_link(w)?'owner_id' OR
 public.booking_by_link('00000000-0000-0000-0000-000000000012') IS NOT NULL THEN RAISE EXCEPTION 'shared link'; END IF;
 BEGIN PERFORM public.lookup_vehicle(w,'34a'); RAISE EXCEPTION 'customer history'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 INSERT INTO public.wash_tickets(wash_id,plate_number,price,service_names,car_size,scheduled_time,pickup_address,customer_phone)
 VALUES(w,'34NEW123',1,array['Basic','Wax'],'sedan',(((now() AT TIME ZONE 'Europe/Istanbul')::date+2)+time '14:00') AT TIME ZONE 'Europe/Istanbul','Test street','5555555555')
 RETURNING * INTO t;
 IF t.discount_percent IS DISTINCT FROM round(25.02*100/110.05,2) THEN RAISE EXCEPTION 'weighted discount'; END IF;
 IF (t.price,t.service_price,t.pickup_fee) IS DISTINCT FROM (110.03,85.03,25::numeric)
 THEN RAISE EXCEPTION 'incorrect price %, %, %',t.price,t.service_price,t.pickup_fee; END IF;
 PERFORM set_config('request.jwt.claim.sub',uid||'1',true);
 BEGIN PERFORM public.vehicle_directory(w,'',0); RAISE EXCEPTION 'admin directory'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
-- Simulate the trusted delivery procedure in the minimal fixture.
DO $$
DECLARE w uuid:='00000000-0000-0000-0000-000000000011'; d uuid; stamp timestamptz;
BEGIN
 PERFORM set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
 UPDATE public.wash_tickets SET status='delivered',payment_method='cash',payment_status='paid',completed_at=now()
   WHERE wash_id=w AND plate_number='34 ABC-123' AND status='waiting';
 IF NOT FOUND OR (SELECT total_debt FROM public.vehicles WHERE wash_id=w AND plate_number='34 ABC-123') IS DISTINCT FROM 50
   THEN RAISE EXCEPTION 'new sale consumed prior debt'; END IF;
 INSERT INTO public.wash_tickets(wash_id,status,plate_number,price,payment_method,payment_status,completed_at)
   VALUES(w,'delivered','34abc123',50,'debt','unpaid',now()-interval '1 day') RETURNING id INTO d;
 UPDATE public.wash_tickets SET payment_method='card',payment_status='paid' WHERE id=d RETURNING debt_collected_at INTO stamp;
 IF stamp IS NULL OR (SELECT total_debt FROM public.vehicles WHERE wash_id=w AND plate_number='34 ABC-123') IS DISTINCT FROM 0
   OR (SELECT total_debt FROM public.vehicles WHERE wash_id<>w AND plate_number='34 ABC-123') IS DISTINCT FROM 51
   THEN RAISE EXCEPTION 'incorrect collection'; END IF;
END $$;
COMMIT;
