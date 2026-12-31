-- Manual rollback-only test; run on staging when available.
BEGIN;
DO $test$
DECLARE
  v_owner uuid;
  v_customer uuid;
  v_wash uuid := gen_random_uuid();
  n integer;
  v_msg text;
BEGIN
  SELECT id INTO STRICT v_owner FROM public.profiles WHERE role='owner' LIMIT 1;
  SELECT id INTO STRICT v_customer FROM public.profiles WHERE role='customer' LIMIT 1;
  INSERT INTO public.washes(id, owner_id, name, custom_ready_msg, staff_perms)
  VALUES(v_wash, v_owner, 'Privacy regression fixture', 'test private template', '{"can_delete":false}'::jsonb);
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub', v_owner::text, true);
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub',v_owner,'role','authenticated')::text,true);
  SELECT count(*),max(custom_ready_msg) INTO n,v_msg FROM public.get_owner_wash_dashboard(v_wash);
  IF n <> 1 OR v_msg IS DISTINCT FROM 'test private template' THEN RAISE EXCEPTION 'owner private dashboard failed'; END IF;
  SELECT count(*) INTO n FROM public.get_owner_wash_dashboard(NULL) d WHERE d.id=v_wash;
  IF n <> 1 THEN RAISE EXCEPTION 'owner default lookup failed'; END IF;
  PERFORM set_config('request.jwt.claim.sub', v_customer::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',v_customer,'role','authenticated')::text,true);
  SELECT count(*) INTO n FROM public.get_owner_wash_dashboard(v_wash);
  IF n <> 0 THEN RAISE EXCEPTION 'unrelated customer read tenant settings'; END IF;
  SELECT count(*) INTO n FROM public.get_owner_wash_dashboard(NULL);
  IF n <> 0 THEN RAISE EXCEPTION 'customer default lookup exposed a tenant'; END IF;
  EXECUTE 'RESET ROLE';
  IF has_function_privilege('anon','public.get_owner_wash_dashboard(uuid)','EXECUTE') THEN RAISE EXCEPTION 'anonymous dashboard call allowed'; END IF;
  INSERT INTO public.wash_staff(wash_id,staff_id) VALUES(v_wash,v_customer);
  EXECUTE 'SET LOCAL ROLE authenticated';
  SELECT count(*) INTO n FROM public.get_owner_wash_dashboard(v_wash);
  IF n <> 1 THEN RAISE EXCEPTION 'authorized team member lookup failed'; END IF;
END;
$test$;
ROLLBACK;
SELECT true AS private_dashboard_regression_passed;
