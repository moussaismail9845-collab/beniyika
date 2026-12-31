-- Manual rollback-only regression. Requires at least one owner, customer and admin profile.
-- Run against a staging database where possible. No fixture is committed.
BEGIN;
DO $test$
DECLARE
  v_owner uuid;
  v_customer uuid;
  v_admin uuid;
  v_wash uuid := gen_random_uuid();
  v_ticket uuid := gen_random_uuid();
  v_token uuid;
  v_count integer;
  v_blocked boolean;
  v_status text;
  v_plan text;
  v_active boolean;
  v_rating numeric;
  v_rating_count integer;
  v_trial timestamptz;
BEGIN
  SELECT id INTO STRICT v_owner FROM public.profiles WHERE role = 'owner' LIMIT 1;
  SELECT id INTO STRICT v_customer FROM public.profiles WHERE role = 'customer' LIMIT 1;
  SELECT id INTO STRICT v_admin FROM public.profiles WHERE role = 'admin' LIMIT 1;
  BEGIN
    EXECUTE 'SET LOCAL ROLE authenticated';
    PERFORM set_config('request.jwt.claim.sub', v_owner::text, true);
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_owner, 'role', 'authenticated')::text, true);
    INSERT INTO public.washes(id, owner_id, name, subscription_status, subscription_plan, is_active, trial_ends_at, rating, rating_count)
    VALUES(v_wash, v_owner, 'Security regression fixture', 'active', 'annual', true, now() + interval '99 days', 1, 999)
    RETURNING subscription_status, subscription_plan, is_active, trial_ends_at, rating, rating_count
    INTO v_status, v_plan, v_active, v_trial, v_rating, v_rating_count;
    IF v_status IS DISTINCT FROM 'trial' OR v_plan IS DISTINCT FROM 'trial'
       OR v_active IS DISTINCT FROM true OR v_rating IS DISTINCT FROM 5
       OR v_rating_count IS DISTINCT FROM 0
       OR v_trial NOT BETWEEN now() + interval '6 days 23 hours' AND now() + interval '7 days 1 hour' THEN
      RAISE EXCEPTION 'owner creation must reset server-managed fields';
    END IF;

    UPDATE public.washes SET name = 'Security regression changed' WHERE id = v_wash;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count <> 1 THEN RAISE EXCEPTION 'owner ordinary edit failed'; END IF;

    v_blocked := false;
    BEGIN UPDATE public.washes SET rating = 2, rating_count = 100 WHERE id = v_wash;
    EXCEPTION WHEN insufficient_privilege THEN v_blocked := true; END;
    IF NOT v_blocked THEN RAISE EXCEPTION 'owner rating edit was allowed'; END IF;

    v_blocked := false;
    BEGIN UPDATE public.washes SET subscription_status = 'active' WHERE id = v_wash;
    EXCEPTION WHEN insufficient_privilege THEN v_blocked := true; END;
    IF NOT v_blocked THEN RAISE EXCEPTION 'owner subscription edit was allowed'; END IF;

    v_blocked := false;
    BEGIN UPDATE public.washes SET trial_ends_at = now() + interval '100 days' WHERE id = v_wash;
    EXCEPTION WHEN insufficient_privilege THEN v_blocked := true; END;
    IF NOT v_blocked THEN RAISE EXCEPTION 'owner trial extension was allowed'; END IF;

    v_blocked := false;
    BEGIN UPDATE public.washes SET owner_id = v_customer WHERE id = v_wash;
    EXCEPTION WHEN insufficient_privilege THEN v_blocked := true; END;
    IF NOT v_blocked THEN RAISE EXCEPTION 'owner reassignment was allowed'; END IF;

    v_blocked := false;
    BEGIN UPDATE public.washes SET subscription_status = 'expired', is_active = false WHERE id = v_wash;
    EXCEPTION WHEN insufficient_privilege THEN v_blocked := true; END;
    IF NOT v_blocked THEN RAISE EXCEPTION 'premature expiry was allowed'; END IF;

    PERFORM set_config('request.jwt.claim.sub', v_customer::text, true);
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_customer, 'role', 'authenticated')::text, true);
    v_blocked := false;
    BEGIN INSERT INTO public.washes(owner_id, name) VALUES(v_customer, 'Invalid customer fixture');
    EXCEPTION WHEN insufficient_privilege THEN v_blocked := true; END;
    IF NOT v_blocked THEN RAISE EXCEPTION 'customer created a wash'; END IF;

    PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
    UPDATE public.washes SET trial_ends_at = now() - interval '1 day' WHERE id = v_wash;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count <> 1 THEN RAISE EXCEPTION 'admin trial setting failed'; END IF;

    PERFORM set_config('request.jwt.claim.sub', v_owner::text, true);
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_owner, 'role', 'authenticated')::text, true);
    UPDATE public.washes SET subscription_status = 'expired', is_active = false WHERE id = v_wash;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count <> 1 THEN RAISE EXCEPTION 'valid expiry failed'; END IF;
    v_blocked := false;
    BEGIN UPDATE public.washes SET subscription_status = 'active', is_active = true WHERE id = v_wash;
    EXCEPTION WHEN insufficient_privilege THEN v_blocked := true; END;
    IF NOT v_blocked THEN RAISE EXCEPTION 'owner reactivation was allowed'; END IF;

    PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
    UPDATE public.washes SET subscription_status = 'active', is_active = true WHERE id = v_wash;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count <> 1 THEN RAISE EXCEPTION 'admin reactivation failed'; END IF;

    PERFORM set_config('request.jwt.claim.sub', v_owner::text, true);
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_owner, 'role', 'authenticated')::text, true);
    v_blocked := false;
    BEGIN
      INSERT INTO public.wash_tickets(wash_id, plate_number, price, status, payment_status, rating)
      VALUES(v_wash, 'SECURITY-TEST-A', 10, 'waiting', 'unpaid', 5);
    EXCEPTION WHEN insufficient_privilege THEN v_blocked := true; END;
    IF NOT v_blocked THEN RAISE EXCEPTION 'direct rating insert was allowed'; END IF;
    INSERT INTO public.wash_tickets(id, wash_id, plate_number, price, status, payment_status)
    VALUES(v_ticket, v_wash, 'SECURITY-TEST-B', 10, 'waiting', 'unpaid')
    RETURNING track_token INTO v_token;
    v_blocked := false;
    BEGIN UPDATE public.wash_tickets SET rating = 5 WHERE id = v_ticket;
    EXCEPTION WHEN insufficient_privilege THEN v_blocked := true; END;
    IF NOT v_blocked THEN RAISE EXCEPTION 'direct ticket rating edit was allowed'; END IF;
    PERFORM public.advance_ticket_status(v_ticket, 'delivered', 'cash');
    PERFORM set_config('request.jwt.claim.sub', v_customer::text, true);
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', v_customer, 'role', 'authenticated')::text, true);
    PERFORM public.submit_ticket_review(v_ticket, 4, 'Regression check', v_token::text);
    SELECT rating, rating_count INTO v_rating, v_rating_count FROM public.washes WHERE id = v_wash;
    IF v_rating IS DISTINCT FROM 4 OR v_rating_count IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'review RPC did not update aggregate rating'; END IF;
    RAISE EXCEPTION USING ERRCODE = 'ZX001', MESSAGE = 'rollback successful test fixtures';
  EXCEPTION WHEN SQLSTATE 'ZX001' THEN NULL;
  END;
END;
$test$;
ROLLBACK;
SELECT true AS security_regression_passed;
