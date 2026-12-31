-- Manual rollback-only regression; requires an owner and customer profile.
-- Run on staging where possible. No production fixture is committed.
BEGIN;
DO $test$
DECLARE
  u uuid;
  o uuid;
  w uuid := gen_random_uuid();
  total numeric;
  fee numeric;
  svc numeric;
  who uuid;
  paid text;
  st text;
  n integer;
  blocked boolean;
BEGIN
  SELECT id INTO STRICT u FROM public.profiles WHERE role='customer' LIMIT 1;
  SELECT id INTO STRICT o FROM public.profiles WHERE role='owner' LIMIT 1;
  INSERT INTO public.washes(id,owner_id,name,subscription_status,is_active) VALUES(w,o,'Booking validation fixture','active',true);
  INSERT INTO public.wash_services(wash_id,name,price,price_sedan,price_suv,price_pickup,pickup_delivery_fee,discount_percent)
  VALUES(w,'Test service A',100,100,100,100,20,0),(w,'Test service B',200,200,200,200,30,10);

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub',u::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated')::text,true);
  INSERT INTO public.wash_tickets(wash_id,customer_id,plate_number,service_name,service_names,car_size,pickup_address,price,service_price,pickup_fee,payment_status,status,scheduled_time)
  VALUES(w,NULL,'TEST-PRICE','Test service A',ARRAY['Test service A','Test service B'],'sedan','Test address',1,1,1,'paid','delivered',now()+interval '1 day')
  RETURNING customer_id,price,pickup_fee,service_price,payment_status,status INTO who,total,fee,svc,paid,st;
  IF who IS DISTINCT FROM u OR total IS DISTINCT FROM 310 OR fee IS DISTINCT FROM 30 OR svc IS DISTINCT FROM 280 OR paid IS DISTINCT FROM 'unpaid' OR st IS DISTINCT FROM 'booked' THEN
    RAISE EXCEPTION 'authoritative multi-service/pickup/payment/identity check failed';
  END IF;
  INSERT INTO public.wash_tickets(wash_id,customer_id,plate_number,service_name,service_names,car_size,price,service_price,pickup_fee,scheduled_time)
  VALUES(w,u,'TEST-NOPICKUP','Test service A',ARRAY['Test service A','Test service B'],'sedan',1,1,100,now()+interval '1 day')
  RETURNING price,pickup_fee,service_price INTO total,fee,svc;
  IF total IS DISTINCT FROM 280 OR fee IS DISTINCT FROM 0 OR svc IS DISTINCT FROM 280 THEN
    RAISE EXCEPTION 'non-pickup price check failed';
  END IF;

  blocked := false;
  BEGIN INSERT INTO public.wash_tickets(wash_id,customer_id,plate_number,service_names,car_size,scheduled_time)
  VALUES(w,o,'TEST-SPOOF',ARRAY['Test service A'],'sedan',now()+interval '1 day');
  EXCEPTION WHEN insufficient_privilege THEN blocked := true; END;
  IF NOT blocked THEN RAISE EXCEPTION 'customer identity spoofing allowed'; END IF;

  blocked := false;
  BEGIN INSERT INTO public.wash_tickets(wash_id,customer_id,plate_number,service_names,car_size,scheduled_time)
  VALUES(w,u,'TEST-DUP',ARRAY['Test service A','Test service A'],'sedan',now()+interval '1 day');
  EXCEPTION WHEN invalid_parameter_value THEN blocked := true; END;
  IF NOT blocked THEN RAISE EXCEPTION 'duplicate service booking allowed'; END IF;

  blocked := false;
  BEGIN INSERT INTO public.wash_tickets(wash_id,customer_id,plate_number,service_names,car_size,scheduled_time)
  VALUES(w,u,'TEST-UNKNOWN',ARRAY['Missing service'],'sedan',now()+interval '1 day');
  EXCEPTION WHEN invalid_parameter_value THEN blocked := true; END;
  IF NOT blocked THEN RAISE EXCEPTION 'unknown service booking allowed'; END IF;

  blocked := false;
  BEGIN INSERT INTO public.wash_tickets(wash_id,customer_id,plate_number,service_names,car_size,scheduled_time)
  VALUES(w,u,'TEST-PAST',ARRAY['Test service A'],'sedan',now()-interval '1 day');
  EXCEPTION WHEN invalid_parameter_value THEN blocked := true; END;
  IF NOT blocked THEN RAISE EXCEPTION 'past appointment allowed'; END IF;

  blocked := false;
  BEGIN INSERT INTO public.wash_tickets(wash_id,customer_id,plate_number,service_names,car_size,scheduled_time,pickup_address,pickup_end_time)
  VALUES(w,u,'TEST-WINDOW',ARRAY['Test service A'],'sedan',now()+interval '2 days','Test address',now()+interval '1 day');
  EXCEPTION WHEN invalid_parameter_value THEN blocked := true; END;
  IF NOT blocked THEN RAISE EXCEPTION 'invalid pickup window allowed'; END IF;

  PERFORM set_config('request.jwt.claim.sub',o::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',o,'role','authenticated')::text,true);
  INSERT INTO public.wash_tickets(wash_id,plate_number,price,status)
  VALUES(w,'TEST-WALKIN',47,'waiting')
  RETURNING price,pickup_fee,service_price,status INTO total,fee,svc,st;
  IF total IS DISTINCT FROM 47 OR fee IS DISTINCT FROM 0 OR svc IS DISTINCT FROM 47 OR st IS DISTINCT FROM 'waiting' THEN
    RAISE EXCEPTION 'owner manual entry changed';
  END IF;
END;
$test$;
ROLLBACK;
SELECT true AS booking_regression_passed;
