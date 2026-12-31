-- Authorized database administrator only. Fixtures always rolled back.
BEGIN;
DO $test$
DECLARE o uuid; u uuid; w uuid:=gen_random_uuid(); t uuid:=gen_random_uuid(); token uuid; j jsonb; n int;
BEGIN
 SELECT id INTO STRICT o FROM public.profiles WHERE role='owner' LIMIT 1;
 SELECT id INTO STRICT u FROM public.profiles WHERE role='customer' LIMIT 1;
 EXECUTE 'SET LOCAL ROLE authenticated';
 PERFORM set_config('request.jwt.claim.sub',o::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',o,'role','authenticated')::text,true);
 INSERT INTO public.washes(id,owner_id,name) VALUES(w,o,'Workflow pickup fixture');
 INSERT INTO public.wash_services(wash_id,name,price,price_sedan,price_suv,price_pickup,pickup_delivery_fee)
 VALUES(w,'Workflow pickup service',40,40,40,40,10);
 PERFORM set_config('request.jwt.claim.sub',u::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated')::text,true);
 INSERT INTO public.wash_tickets(id,wash_id,customer_id,customer_name,plate_number,service_name,service_names,car_size,scheduled_time,pickup_address,pickup_lat,pickup_lng,pickup_end_time,price)
 VALUES(t,w,u,'Pickup fixture','WF-PICKUP','Workflow pickup service',ARRAY['Workflow pickup service'],'sedan',now()+interval '1 day','Fixture address',37.0,37.0,now()+interval '25 hours',1)
 RETURNING track_token INTO token;
 PERFORM set_config('request.jwt.claim.sub',o::text,true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',o,'role','authenticated')::text,true);
 UPDATE public.wash_tickets SET status='picking_up' WHERE id=t AND status='booked';
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'pickup start failed'; END IF;
 PERFORM public.advance_ticket_status(t,'waiting',null);
 PERFORM public.advance_ticket_status(t,'washing',null);
 PERFORM public.advance_ticket_status(t,'ready',null);
 UPDATE public.wash_tickets SET status='returning' WHERE id=t AND status='ready';
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'return route failed'; END IF;
 PERFORM public.advance_ticket_status(t,'delivered','cash');
 SELECT public.get_ticket_by_track_token(token::text) INTO j;
 IF j->>'status' <> 'delivered' OR j->>'started_at' IS NULL OR j->>'ready_at' IS NULL OR j->>'completed_at' IS NULL OR j ? 'pickup_address' THEN
 RAISE EXCEPTION 'pickup timeline failed';
 END IF;
END
$test$;
ROLLBACK;
SELECT true AS pickup_workflow_regression_passed;
