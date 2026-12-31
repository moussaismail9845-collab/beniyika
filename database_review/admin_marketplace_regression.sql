-- Manual rollback-only regression; run on staging when available.
BEGIN;
DO $test$
DECLARE
  a uuid;
  u uuid;
  w1 uuid := gen_random_uuid();
  w2 uuid := gen_random_uuid();
  w3 uuid := gen_random_uuid();
  n integer;
BEGIN
  SELECT id INTO STRICT a FROM public.profiles WHERE role='admin' LIMIT 1;
  SELECT id INTO STRICT u FROM public.profiles WHERE role='customer' LIMIT 1;
  INSERT INTO public.washes(id,owner_id,name,city,subscription_status,trial_ends_at,is_active)
  VALUES(w1,a,'Private marketplace fixture A','TEST-PRIVATE-CITY','active',NULL,true),
        (w2,a,'Private marketplace fixture B','TEST-PRIVATE-CITY','trial',now()-interval '1 day',true),
        (w3,a,'Private marketplace fixture C','TEST-PRIVATE-CITY','trial',now()+interval '1 day',true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM set_config('request.jwt.claim.sub',u::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated')::text,true);
  SELECT count(*) INTO n FROM public.get_admin_washes();
  IF n <> 0 THEN RAISE EXCEPTION 'customer read admin subscription list'; END IF;
  SELECT count(*) INTO n FROM public.get_marketplace_washes('TEST-PRIVATE-CITY','Private marketplace fixture',0,21);
  IF n <> 2 THEN RAISE EXCEPTION 'marketplace expiry filter failed'; END IF;
  SELECT count(*) INTO n FROM public.get_marketplace_washes('TEST-PRIVATE-CITY','Private marketplace fixture',1,1) WHERE id=w3;
  IF n <> 1 THEN RAISE EXCEPTION 'marketplace pagination failed'; END IF;
  PERFORM set_config('request.jwt.claim.sub',a::text,true);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
  SELECT count(*) INTO n FROM public.get_admin_washes() WHERE id IN(w1,w2,w3);
  IF n <> 3 THEN RAISE EXCEPTION 'admin cannot see expired wash'; END IF;
END;
$test$;
ROLLBACK;
SELECT true AS admin_marketplace_security_passed;
