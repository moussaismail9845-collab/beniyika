-- Run after the proposed migration in the disposable fixture.
-- All-zero account digits are deliberately synthetic; checksum only is valid.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
DO $$
BEGIN
  IF public.get_owner_subscription('00000000-0000-0000-0000-000000000010')->'config' <> 'null'::jsonb THEN
    RAISE EXCEPTION 'Payment configuration must start unset';
  END IF;
  BEGIN
    PERFORM public.admin_subscription_config(100,1000,'FIXTURE','TR470000000000000000000000',NULL);
    RAISE EXCEPTION 'Owner configured bank settings';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.get_owner_subscription('00000000-0000-0000-0000-000000000013');
    RAISE EXCEPTION 'Cross-owner read allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.get_admin_subscriptions();
    RAISE EXCEPTION 'Owner read admin inbox';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
SELECT public.admin_subscription_config(120,1200,'FIXTURE','TR470000000000000000000000',NULL);
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
DO $$
DECLARE q jsonb; next_q jsonb;
BEGIN
  q:=public.create_subscription_quote('00000000-0000-0000-0000-000000000010','monthly');
  next_q:=public.create_subscription_quote('00000000-0000-0000-0000-000000000010','annual');
  IF q->>'id'<>next_q->>'id' OR q->>'amount'<>'120.00' OR next_q->>'plan'<>'monthly' THEN
    RAISE EXCEPTION 'Quote immutable/idempotent selection failed: %',q;
  END IF;
  PERFORM set_config('test.quote_id',q->>'id',false);
  BEGIN
    PERFORM public.create_subscription_quote('00000000-0000-0000-0000-000000000012','monthly');
    RAISE EXCEPTION 'Archived wash quoted';
  EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
  END;
  BEGIN
    PERFORM public.review_subscription_transfer((q->>'id')::uuid,true);
    RAISE EXCEPTION 'Owner approved own request';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
DO $$
BEGIN
  IF jsonb_array_length(public.get_admin_subscriptions()->'requests')<>0 THEN RAISE EXCEPTION 'Draft visible to admin'; END IF;
  PERFORM public.admin_subscription_config(150,1500,'UPDATED FIXTURE','TR470000000000000000000000',NULL);
  BEGIN
    PERFORM public.review_subscription_transfer(current_setting('test.quote_id')::uuid,true);
    RAISE EXCEPTION 'Unsubmitted quote approved';
  EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL;
  END;
END $$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
DO $$
DECLARE q jsonb; repeat_q jsonb;
BEGIN
  q:=public.submit_subscription_transfer(current_setting('test.quote_id')::uuid);
  repeat_q:=public.submit_subscription_transfer(current_setting('test.quote_id')::uuid);
  IF q->>'status'<>'pending' OR q->>'amount'<>'120.00' OR q->>'beneficiary'<>'FIXTURE' OR q<>repeat_q THEN
    RAISE EXCEPTION 'Submit changed quoted payment details';
  END IF;
  IF public.get_owner_subscription('00000000-0000-0000-0000-000000000010')->>'status'<>'trial' THEN
    RAISE EXCEPTION 'Owner submission activated subscription';
  END IF;
END $$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
DO $$
DECLARE q jsonb; repeat_q jsonb;
BEGIN
  IF jsonb_array_length(public.get_admin_subscriptions()->'requests')<>1 THEN RAISE EXCEPTION 'Pending request missing or duplicated'; END IF;
  q:=public.review_subscription_transfer(current_setting('test.quote_id')::uuid,true);
  repeat_q:=public.review_subscription_transfer(current_setting('test.quote_id')::uuid,true);
  IF q->>'status'<>'approved' OR q<>repeat_q OR q->>'activated_until' IS NULL THEN
    RAISE EXCEPTION 'Approval failed or double-applied';
  END IF;
  PERFORM set_config('test.paid_until',q->>'activated_until',false);
  BEGIN
    UPDATE public.washes SET subscription_status='trial' WHERE id='00000000-0000-0000-0000-000000000010';
    RAISE EXCEPTION 'Direct paid subscription override allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
DO $$
DECLARE q jsonb;
BEGIN
  IF public.get_owner_subscription('00000000-0000-0000-0000-000000000010')->>'status'<>'active' THEN RAISE EXCEPTION 'Owner not activated'; END IF;
  q:=public.create_subscription_quote('00000000-0000-0000-0000-000000000010','annual');
  q:=public.submit_subscription_transfer((q->>'id')::uuid);
  PERFORM set_config('test.renew_id',q->>'id',false);
END $$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
DO $$
DECLARE q jsonb;
BEGIN
  q:=public.review_subscription_transfer(current_setting('test.renew_id')::uuid,true);
  IF (q->>'activated_until')::timestamptz <> current_setting('test.paid_until')::timestamptz + interval '1 year' THEN
    RAISE EXCEPTION 'Renewal did not extend existing active expiry';
  END IF;
END $$;
-- Trusted fixture-only change to simulate elapsed deadline, not production SQL.
RESET ROLE;
UPDATE public.washes SET paid_subscription_ends_at=now()-interval '1 minute'
  WHERE id='00000000-0000-0000-0000-000000000010';
CREATE TABLE public.synthetic_work(wash_id uuid);
CREATE TRIGGER subscription_check BEFORE INSERT ON public.synthetic_work
FOR EACH ROW EXECUTE FUNCTION public.require_wash_subscription();
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
DO $$
BEGIN
  IF EXISTS(SELECT 1 FROM public.get_marketplace_washes() WHERE id='00000000-0000-0000-0000-000000000010') THEN
    RAISE EXCEPTION 'Expired paid wash still listed';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.get_marketplace_washes() WHERE id='00000000-0000-0000-0000-000000000011') THEN
    RAISE EXCEPTION 'Legacy active wash incorrectly expired';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.get_owner_wash_dashboard() WHERE id='00000000-0000-0000-0000-000000000010' AND subscription_status='expired') THEN
    RAISE EXCEPTION 'Owner effective paid status did not expire';
  END IF;
END $$;
RESET ROLE;
DO $$
BEGIN
  BEGIN
    INSERT INTO public.synthetic_work VALUES('00000000-0000-0000-0000-000000000010');
    RAISE EXCEPTION 'Expired subscription accepted work';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM<>'subscription expired' THEN RAISE; END IF;
  END;
  INSERT INTO public.synthetic_work VALUES('00000000-0000-0000-0000-000000000011');
END $$;
SET ROLE anon;
DO $$
BEGIN
  BEGIN
    PERFORM public.get_owner_subscription('00000000-0000-0000-0000-000000000010');
    RAISE EXCEPTION 'Anonymous read allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
RESET ROLE;
