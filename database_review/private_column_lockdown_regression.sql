-- Manual database regression, run only as an authorized database administrator.
-- Temporary test changes are rolled back; no fixture rows persist.
BEGIN;
DO $test$
DECLARE
  o uuid;
  u uuid;
  a uuid;
  w uuid := gen_random_uuid();
  t uuid := gen_random_uuid();
  t2 uuid := gen_random_uuid();
  token uuid;
  n integer;
  col text;
  actor text;
  blocked boolean;
  msg text;
  v_state text;
  v_price numeric;
  v_review numeric;
  payload jsonb;
BEGIN
  SELECT id INTO STRICT o FROM public.profiles WHERE role='owner' LIMIT 1;
  SELECT id INTO STRICT u FROM public.profiles WHERE role='customer' LIMIT 1;
  SELECT id INTO STRICT a FROM public.profiles WHERE role='admin' LIMIT 1;

  FOREACH actor IN ARRAY ARRAY['anon','authenticated'] LOOP
    FOREACH col IN ARRAY ARRAY['owner_id','created_at','owner_pin','staff_pin','staff_perms',
      'subscription_plan','subscription_status','trial_ends_at','custom_ready_msg','custom_debt_msg'] LOOP
      IF has_column_privilege(actor,'public.washes',col,'SELECT') THEN
        RAISE EXCEPTION 'private column remains readable: % %',actor,col;
      END IF;
    END LOOP;
    IF has_table_privilege(actor,'public.washes','TRUNCATE')
       OR has_table_privilege(actor,'public.wash_tickets','TRIGGER')
       OR has_function_privilege(actor,'public.advance_ticket_status_internal(uuid,text,text)','EXECUTE')
       OR has_function_privilege(actor,'public.handle_new_user()','EXECUTE') THEN
      RAISE EXCEPTION 'unnecessary privileged access remains';
    END IF;
  END LOOP;

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub',o::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',o,'role','authenticated')::text,true);

  INSERT INTO public.washes(id,owner_id,name,custom_ready_msg,staff_perms)
  VALUES(w,o,'Privacy lockdown fixture','secret fixture','{"can_delete":false}'::jsonb);
  SELECT custom_ready_msg,subscription_status INTO msg,v_state
  FROM public.get_owner_wash_dashboard(w);
  IF msg IS DISTINCT FROM 'secret fixture' OR v_state IS DISTINCT FROM 'trial' THEN RAISE EXCEPTION 'owner private settings unavailable'; END IF;

  UPDATE public.washes SET custom_ready_msg='changed fixture',is_open=false WHERE id=w;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n <> 1 THEN RAISE EXCEPTION 'owner settings update failed'; END IF;

  blocked:=false;
  BEGIN PERFORM owner_id FROM public.washes WHERE id=w;
  EXCEPTION WHEN insufficient_privilege THEN blocked:=true; END;
  IF NOT blocked THEN RAISE EXCEPTION 'owner direct private access unexpectedly allowed'; END IF;
  IF NOT beniyika_private.can_manage_wash_logo(w::text||'/example.png')
     OR beniyika_private.can_manage_wash_logo('invalid/example.png') THEN RAISE EXCEPTION 'logo authorization failed'; END IF;
  SELECT count(*) INTO n FROM public.get_wash_pins(w);
  IF n <> 1 THEN RAISE EXCEPTION 'owner PIN RPC broken'; END IF;

  INSERT INTO public.wash_services(wash_id,name,price,price_sedan,price_suv,price_pickup)
  VALUES(w,'Regression wash',42,42,42,42);

  PERFORM set_config('request.jwt.claim.sub',u::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated')::text,true);
  SELECT count(*) INTO n FROM public.get_owner_wash_dashboard(w);
  IF n <> 0 OR beniyika_private.can_manage_wash_logo(w::text||'/example.png')
    OR beniyika_private.can_delete_wash_ticket(w) THEN RAISE EXCEPTION 'unrelated customer gained private access'; END IF;
  SELECT count(*) INTO n FROM public.get_admin_washes();
  IF n <> 0 THEN RAISE EXCEPTION 'customer can access admin list'; END IF;
  SELECT count(*) INTO n FROM public.get_marketplace_washes(NULL,'Privacy lockdown fixture',0,10) WHERE id=w;
  IF n <> 1 THEN RAISE EXCEPTION 'public marketplace failed'; END IF;
  INSERT INTO public.wash_tickets(id,wash_id,customer_id,plate_number,service_name,service_names,car_size,scheduled_time,price)
  VALUES(t,w,u,'PRIVACY-TEST','Regression wash',ARRAY['Regression wash'],'sedan',now()+interval '1 day',1)
  RETURNING track_token,price INTO token,v_price;
  IF v_price IS DISTINCT FROM 42 OR token IS NULL THEN RAISE EXCEPTION 'customer booking failed after grant restrictions'; END IF;

  PERFORM set_config('request.jwt.claim.sub',o::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',o,'role','authenticated')::text,true);
  PERFORM public.advance_ticket_status(t,'delivered','cash');
  INSERT INTO public.wash_tickets(id,wash_id,plate_number,price,status)
  VALUES(t2,w,'PRIVACY-WALKIN',25,'waiting');
  DELETE FROM public.wash_tickets WHERE id=t2;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>1 THEN RAISE EXCEPTION 'authorized owner ticket delete failed'; END IF;

  EXECUTE 'SET LOCAL ROLE anon';
  PERFORM set_config('request.jwt.claim.sub','',true);
  PERFORM set_config('request.jwt.claims','{"role":"anon"}',true);
  SELECT public.get_ticket_by_track_token(token::text) INTO payload;
  IF payload IS NULL OR payload ? 'customer_phone' OR payload ? 'pickup_address' OR payload ? 'customer_name' THEN RAISE EXCEPTION 'public tracking privacy failed'; END IF;
  PERFORM public.submit_ticket_inquiry(t,'Regression inquiry',token::text);
  PERFORM public.submit_ticket_review(t,4,'Regression review',token::text);

  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub',a::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
  SELECT count(*) INTO n FROM public.get_admin_washes() WHERE id=w;
  IF n<>1 THEN RAISE EXCEPTION 'admin dashboard failed'; END IF;
  UPDATE public.washes SET subscription_status='active',is_active=true WHERE id=w;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>1 THEN RAISE EXCEPTION 'admin subscription edit failed'; END IF;
  SELECT rating INTO v_review FROM public.washes WHERE id=w;
  IF v_review IS DISTINCT FROM 4 THEN RAISE EXCEPTION 'public review aggregate failed'; END IF;
END;
$test$;
ROLLBACK;
SELECT true AS privacy_lockdown_regression_passed;
