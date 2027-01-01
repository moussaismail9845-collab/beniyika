-- Isolated test database ONLY, after subscription fixture + tests.
BEGIN;
ALTER TABLE public.washes ADD COLUMN lat double precision, ADD COLUMN lng double precision, ADD COLUMN working_hours text;
CREATE TABLE public.wash_tickets (id uuid default gen_random_uuid(),wash_id uuid,customer_id uuid,
 pickup_address text,customer_phone text,plate_number text,status text,price numeric,completed_at timestamptz,created_at timestamptz default now(),
 payment_method text,payment_status text,scheduled_time timestamptz,is_appointment boolean,pickup_end_time timestamptz);
CREATE TABLE public.expenses(wash_id uuid,title text,amount numeric,created_at timestamptz default now());
CREATE TABLE public.daily_closings(wash_id uuid,closing_day date,closed_at timestamptz,cars_count int,
 total_debt numeric,total_cash numeric,total_card numeric,total_expenses numeric,unique(wash_id,closing_day));
CREATE TABLE public.vehicles(wash_id uuid,plate_number text,customer_name text,customer_phone text,
 total_debt numeric,loyalty_points int,car_brand text,car_model text);
CREATE FUNCTION public.update_wash_pins(uuid,text,text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF $2='fail' THEN RAISE EXCEPTION 'mock PIN rejected'; END IF; END $$;
GRANT SELECT,INSERT,UPDATE ON public.wash_tickets,public.expenses,public.daily_closings TO authenticated;
\ir ../supabase/migrations/20270101094530_cash_and_access.sql
\ir ../supabase/migrations/20270101094534_workflow.sql
ALTER TABLE public.wash_tickets ENABLE ROW LEVEL SECURITY;
CREATE POLICY fixture_read ON public.wash_tickets FOR ALL TO authenticated USING (true);
UPDATE public.washes SET is_open=true,latitude=40,longitude=30 WHERE id='00000000-0000-0000-0000-000000000011';
INSERT INTO public.vehicles(wash_id,plate_number,customer_name) VALUES('00000000-0000-0000-0000-000000000011','27 OLD-444','fixture');
INSERT INTO public.washes(id,owner_id,name,is_active,subscription_status,latitude,longitude)
 SELECT gen_random_uuid(),'00000000-0000-0000-0000-000000000003','A'||i,true,'active',10,10 FROM generate_series(1,30)i;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
DO $$
DECLARE w uuid:='00000000-0000-0000-0000-000000000011'; t uuid; d date:=(now() at time zone 'Europe/Istanbul')::date;
BEGIN
 IF EXISTS(SELECT FROM public.admin_wash_page()) THEN RAISE EXCEPTION 'owner saw admin'; END IF;
 IF (SELECT id FROM public.browse_washes(NULL,NULL,0,1,40,30)) IS DISTINCT FROM w THEN RAISE EXCEPTION 'nearest missing'; END IF;
 IF public.lookup_vehicle(w,'27OLD444')#>>'{vehicle,customer_name}' IS DISTINCT FROM 'fixture' THEN RAISE EXCEPTION 'plate lookup'; END IF;
 INSERT INTO public.wash_tickets(wash_id,status,plate_number) VALUES(w,'waiting','27old444') RETURNING id INTO t;
 IF NOT EXISTS(SELECT FROM public.wash_tickets WHERE id=t AND plate_number='27 OLD-444') THEN RAISE EXCEPTION 'walk-in mismatch'; END IF;
 BEGIN INSERT INTO public.wash_tickets(wash_id,status,plate_number) VALUES(w,'waiting','27 OLD444'); RAISE EXCEPTION 'duplicate active plate'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  PERFORM public.save_wash_profile(w,'{"name":"partial"}','fail','');
  RAISE EXCEPTION 'should fail';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'mock PIN rejected' THEN RAISE; END IF; END;
 IF EXISTS(SELECT FROM public.washes WHERE name='partial') THEN RAISE EXCEPTION 'partial update'; END IF;
 INSERT INTO public.wash_tickets(wash_id,status,completed_at,payment_method,payment_status,price)
 VALUES(w,'delivered',now()-interval '1 day','debt','unpaid',150) RETURNING id INTO t;
 UPDATE public.wash_tickets SET payment_status='paid',payment_method='cash' WHERE id=t;
 IF NOT EXISTS(SELECT FROM public.wash_tickets WHERE id=t AND debt_collected_at IS NOT NULL) THEN RAISE EXCEPTION 'no collection'; END IF;
 BEGIN INSERT INTO public.expenses VALUES(w,'bad',-1); RAISE EXCEPTION 'accepted negative';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Invalid expense' THEN RAISE; END IF; END;
 INSERT INTO public.expenses(wash_id,title,amount) VALUES(w,'soap',10);
 BEGIN INSERT INTO public.daily_closings VALUES(w,d,now(),0,0,150,0,0); RAISE EXCEPTION 'accepted stale';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'CASH_CHANGED' THEN RAISE; END IF; END;
 INSERT INTO public.daily_closings VALUES(w,d,now(),0,0,150,0,10);
 BEGIN INSERT INTO public.daily_closings VALUES(w,d,now(),0,0,150,0,10); RAISE EXCEPTION 'duplicate close'; EXCEPTION WHEN unique_violation THEN NULL; END;
 INSERT INTO public.wash_tickets(wash_id,status,customer_id,is_appointment,scheduled_time)
 VALUES(w,'booked',auth.uid(),true,now()+interval '2 days') RETURNING id INTO t;
 IF EXISTS(SELECT FROM public.wash_tickets WHERE id=t AND visit_accepted_at IS NOT NULL) THEN RAISE EXCEPTION 'manual request was auto-approved'; END IF;
 PERFORM set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
 BEGIN PERFORM public.accept_visit(t,now()+interval '2 days'); RAISE EXCEPTION 'cross-tenant acceptance';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Appointment changed or unavailable' THEN RAISE; END IF; END;
 BEGIN PERFORM public.change_my_visit(t,true); RAISE EXCEPTION 'cross-tenant cancellation';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
 PERFORM public.accept_visit(t,now()+interval '2 days');
 IF NOT EXISTS(SELECT FROM public.wash_tickets WHERE id=t AND visit_accepted_at IS NOT NULL) THEN RAISE EXCEPTION 'manual acceptance missing'; END IF;
 PERFORM public.change_my_visit(t,false,now()+interval '3 days');
 IF EXISTS(SELECT FROM public.wash_tickets WHERE id=t AND visit_accepted_at IS NOT NULL) THEN RAISE EXCEPTION 'reschedule needs fresh approval'; END IF;
 PERFORM public.change_my_visit(t,true);
 BEGIN PERFORM public.change_my_visit(t,true); RAISE EXCEPTION 'cancelled twice'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE public.washes SET working_hours='09:00-09:15',slot_minutes=30,slot_capacity=1 WHERE id=w;
  RAISE EXCEPTION 'accepted impossible schedule'; EXCEPTION WHEN check_violation THEN NULL; END;
 UPDATE public.washes SET working_hours='09:00-17:00',slot_minutes=30,slot_capacity=1 WHERE id=w;
 UPDATE public.washes SET is_active=false WHERE id=w;
 BEGIN
  INSERT INTO public.wash_tickets(wash_id,status,scheduled_time) VALUES(w,'booked',((d+1)+time '09:00') AT TIME ZONE 'Europe/Istanbul');
  RAISE EXCEPTION 'archived accepted';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'VISIT_UNAVAILABLE' THEN RAISE; END IF; END;
 UPDATE public.washes SET is_active=true WHERE id=w;
 INSERT INTO public.wash_tickets(wash_id,status,scheduled_time) VALUES(w,'booked',((d+1)+time '09:00') AT TIME ZONE 'Europe/Istanbul');
 IF jsonb_array_length(public.available_visit_times(w,d+1))<>15 THEN RAISE EXCEPTION 'invalid availability'; END IF;
 BEGIN
  INSERT INTO public.wash_tickets(wash_id,status,scheduled_time) VALUES(w,'booked',((d+1)+time '09:00') AT TIME ZONE 'Europe/Istanbul');
  RAISE EXCEPTION 'slot conflict missed';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'VISIT_UNAVAILABLE' THEN RAISE; END IF; END;
 PERFORM set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
 BEGIN PERFORM public.lookup_vehicle(w,'27OLD444'); RAISE EXCEPTION 'cross lookup'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF EXISTS(SELECT FROM public.wash_tickets WHERE status='delivered') THEN RAISE EXCEPTION 'unprivileged cash'; END IF;
 IF has_function_privilege('anon','public.admin_wash_page()','execute') THEN RAISE EXCEPTION 'anon'; END IF;
END $$;
RESET ROLE;
-- Exercise the existing booking guard together with the new scheduling trigger.
ALTER TABLE public.wash_tickets ADD COLUMN service_name text, ADD COLUMN service_names text[],
 ADD COLUMN car_size text, ADD COLUMN service_price numeric, ADD COLUMN pickup_fee numeric,
 ADD COLUMN pickup_lat numeric, ADD COLUMN pickup_lng numeric, ADD COLUMN rating int, ADD COLUMN review_note text,
 ADD COLUMN customer_inquiry text, ADD COLUMN inquiry_unread boolean, ADD COLUMN review_unread boolean,
 ADD COLUMN is_closed_day boolean, ADD COLUMN started_at timestamptz, ADD COLUMN ready_at timestamptz,
 ADD COLUMN vehicle_id uuid, ADD COLUMN created_by uuid, ADD COLUMN track_token uuid;
CREATE FUNCTION public.is_wash_owner(w uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
 SELECT EXISTS(SELECT FROM public.washes WHERE id=w AND owner_id=auth.uid()) $$;
CREATE TABLE public.wash_services(wash_id uuid,name text,price numeric,price_sedan numeric,price_suv numeric,price_pickup numeric,pickup_delivery_fee numeric);
GRANT SELECT ON public.wash_services TO authenticated;
INSERT INTO public.wash_services VALUES('00000000-0000-0000-0000-000000000011','Basic',90,100,120,150,25);
\ir ../supabase/migrations/20261231110148_harden_customer_booking_and_service_price.sql
CREATE TRIGGER fixture_guard BEFORE INSERT ON public.wash_tickets FOR EACH ROW EXECUTE FUNCTION public.guard_customer_booking();
CREATE TRIGGER fixture_pickup BEFORE INSERT ON public.wash_tickets FOR EACH ROW EXECUTE FUNCTION public.add_customer_pickup_fee();
INSERT INTO public.profiles VALUES('00000000-0000-0000-0000-000000000004','customer');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',true);
DO $$
DECLARE w uuid:='00000000-0000-0000-0000-000000000011'; visit public.wash_tickets%ROWTYPE;
 d date:=(now() AT TIME ZONE 'Europe/Istanbul')::date+1;
BEGIN
 INSERT INTO public.wash_tickets(wash_id,plate_number,price,service_name,car_size,scheduled_time,pickup_address,customer_phone)
 VALUES(w,'CUSTOMER',1,'Basic','suv',(d+time '10:30') AT TIME ZONE 'Europe/Istanbul','Test street','5555555555')
 RETURNING * INTO visit;
 IF visit.price IS DISTINCT FROM 145 OR visit.customer_id IS DISTINCT FROM auth.uid() OR visit.status IS DISTINCT FROM 'booked'
 OR visit.visit_accepted_at IS NULL THEN RAISE EXCEPTION 'Invalid confirmed visit'; END IF;
 PERFORM public.change_my_visit(visit.id,true);
END $$;
RESET ROLE;
ROLLBACK;
