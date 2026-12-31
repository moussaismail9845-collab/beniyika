-- Run as authorized database administrator; all fixtures rolled back.
BEGIN;
DO $test$
DECLARE
  o uuid; u uuid; w uuid := gen_random_uuid(); t uuid := gen_random_uuid();
  token uuid; first_started timestamptz; first_ready timestamptz;
  result jsonb; blocked boolean; points integer; req uuid := gen_random_uuid();
BEGIN
  SELECT id INTO STRICT o FROM public.profiles WHERE role='owner' LIMIT 1;
  SELECT id INTO STRICT u FROM public.profiles WHERE role='customer' LIMIT 1;
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub',o::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',o,'role','authenticated')::text,true);
  INSERT INTO public.washes(id,owner_id,name) VALUES(w,o,'Workflow regression fixture');
  INSERT INTO public.wash_tickets(id,wash_id,plate_number,price,status,client_request_id)
  VALUES(t,w,'WORKFLOW-TEST',20,'waiting',req) RETURNING track_token INTO token;
  blocked := false;
  BEGIN
    INSERT INTO public.wash_tickets(wash_id,plate_number,price,status,client_request_id)
      VALUES(w,'WORKFLOW-DUPLICATE',25,'waiting',req);
  EXCEPTION WHEN unique_violation THEN blocked := true;
  END;
  IF NOT blocked THEN RAISE EXCEPTION 'request UUID not unique'; END IF;
  PERFORM public.advance_ticket_status(t,'washing',null);
  SELECT started_at INTO first_started FROM public.wash_tickets WHERE id=t;
  -- Set a historical marker for the test so a reset can be detected within this transaction.
  UPDATE public.wash_tickets SET started_at=first_started-interval '1 minute' WHERE id=t;
  SELECT started_at INTO first_started FROM public.wash_tickets WHERE id=t;
  PERFORM public.advance_ticket_status(t,'washing',null);
  IF (SELECT started_at FROM public.wash_tickets WHERE id=t) IS DISTINCT FROM first_started THEN
    RAISE EXCEPTION 'repeated washing reset timestamp';
  END IF;
  PERFORM public.advance_ticket_status(t,'ready',null);
  SELECT ready_at INTO first_ready FROM public.wash_tickets WHERE id=t;
  UPDATE public.wash_tickets SET ready_at=first_ready-interval '15 seconds' WHERE id=t;
  SELECT ready_at INTO first_ready FROM public.wash_tickets WHERE id=t;
  PERFORM public.advance_ticket_status(t,'ready',null);
  IF (SELECT ready_at FROM public.wash_tickets WHERE id=t) IS DISTINCT FROM first_ready THEN
    RAISE EXCEPTION 'repeated ready reset timestamp';
  END IF;
  blocked:=false;
  BEGIN PERFORM public.advance_ticket_status(t,'washing',null);
  EXCEPTION WHEN raise_exception THEN blocked:=true; END;
  IF NOT blocked THEN RAISE EXCEPTION 'stale transition was accepted'; END IF;
  PERFORM set_config('request.jwt.claim.sub',u::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated')::text,true);
  blocked:=false;
  BEGIN PERFORM public.advance_ticket_status(t,'delivered','cash');
  EXCEPTION WHEN raise_exception THEN blocked:=true; END;
  IF NOT blocked THEN RAISE EXCEPTION 'unrelated customer advanced stage'; END IF;
  PERFORM set_config('request.jwt.claim.sub',o::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',o,'role','authenticated')::text,true);
  PERFORM public.advance_ticket_status(t,'delivered','cash');
  blocked:=false;
  BEGIN PERFORM public.advance_ticket_status(t,'delivered','debt');
  EXCEPTION WHEN raise_exception THEN blocked:=true; END;
  IF NOT blocked THEN RAISE EXCEPTION 'duplicate delivery was accepted'; END IF;
  SELECT loyalty_points INTO points FROM public.vehicles WHERE wash_id=w AND plate_number='WORKFLOW-TEST';
  IF points IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'duplicate reward'; END IF;
  EXECUTE 'SET LOCAL ROLE anon';
  PERFORM set_config('request.jwt.claim.sub','',true);
  PERFORM set_config('request.jwt.claims','{"role":"anon"}',true);
  SELECT public.get_ticket_by_track_token(token::text) INTO result;
  IF result->>'completed_at' IS NULL OR result ? 'customer_phone' OR result ? 'customer_name' OR result ? 'pickup_address' OR result->>'status' <> 'delivered' THEN
    RAISE EXCEPTION 'token payload incorrect or unsafe';
  END IF;
  IF public.get_ticket_by_track_token(gen_random_uuid()::text) IS NOT NULL THEN
    RAISE EXCEPTION 'invalid token returned data';
  END IF;
END
$test$;
ROLLBACK;
SELECT true AS workflow_regression_passed;
