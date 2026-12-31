-- PROPOSED ONLY. Do not apply without owner approval and disposable database checks.
-- Legacy active subscriptions have NULL paid expiry and remain unchanged.
ALTER TABLE public.washes ADD COLUMN IF NOT EXISTS paid_subscription_ends_at timestamptz;

CREATE OR REPLACE FUNCTION public.protect_paid_subscription_expiry()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $$
BEGIN
  IF current_user IN ('anon','authenticated') THEN
    IF TG_OP='INSERT' AND NEW.paid_subscription_ends_at IS NOT NULL THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Paid expiry is server managed';
    ELSIF TG_OP='UPDATE' AND (NEW.paid_subscription_ends_at IS DISTINCT FROM OLD.paid_subscription_ends_at
      OR (OLD.paid_subscription_ends_at IS NOT NULL AND (
        NEW.subscription_status IS DISTINCT FROM OLD.subscription_status
        OR NEW.subscription_plan IS DISTINCT FROM OLD.subscription_plan
        OR NEW.trial_ends_at IS DISTINCT FROM OLD.trial_ends_at))) THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Paid subscriptions must be changed through approved transfer requests';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
CREATE OR REPLACE TRIGGER zz_protect_paid_subscription_expiry
BEFORE INSERT OR UPDATE ON public.washes
FOR EACH ROW EXECUTE FUNCTION public.protect_paid_subscription_expiry();
REVOKE ALL ON FUNCTION public.protect_paid_subscription_expiry() FROM PUBLIC,anon,authenticated;

CREATE TABLE beniyika_private.subscription_payment_config (
  singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
  monthly_price numeric(12,2) NOT NULL CHECK(monthly_price > 0),
  annual_price numeric(12,2) NOT NULL CHECK(annual_price > 0),
  beneficiary text NOT NULL CHECK(length(btrim(beneficiary)) BETWEEN 1 AND 200),
  iban text NOT NULL CHECK(iban ~ '^TR[0-9]{24}$'),
  support_phone text,
  updated_at timestamptz NOT NULL DEFAULT statement_timestamp()
);
CREATE TABLE beniyika_private.subscription_payment_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  wash_id uuid NOT NULL REFERENCES public.washes(id) ON DELETE RESTRICT,
  owner_id uuid NOT NULL,
  wash_name text NOT NULL,
  plan text NOT NULL CHECK(plan IN ('monthly','annual')),
  amount numeric(12,2) NOT NULL CHECK(amount > 0),
  currency text NOT NULL DEFAULT 'TRY' CHECK(currency='TRY'),
  beneficiary text NOT NULL,
  iban text NOT NULL,
  status text NOT NULL DEFAULT 'draft' CHECK(status IN ('draft','pending','approved','rejected')),
  created_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  submitted_at timestamptz,
  reviewed_at timestamptz,
  reviewed_by uuid,
  activated_until timestamptz
);
CREATE UNIQUE INDEX subscription_one_open_request
  ON beniyika_private.subscription_payment_requests(wash_id)
  WHERE status IN ('draft','pending');
CREATE INDEX subscription_pending_time
  ON beniyika_private.subscription_payment_requests(submitted_at)
  WHERE status='pending';
ALTER TABLE beniyika_private.subscription_payment_config ENABLE ROW LEVEL SECURITY;
ALTER TABLE beniyika_private.subscription_payment_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE beniyika_private.subscription_payment_config,beniyika_private.subscription_payment_requests FROM PUBLIC,anon,authenticated;
-- All access is via tightly scoped functions, no direct Data API permissions.

CREATE OR REPLACE FUNCTION public.get_owner_subscription(p_wash_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE w public.washes%ROWTYPE; q jsonb; cfg jsonb; last_status text;
BEGIN
  SELECT * INTO w FROM public.washes WHERE id=p_wash_id AND owner_id=auth.uid();
  IF NOT FOUND OR auth.uid() IS NULL THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Owner required'; END IF;
  SELECT to_jsonb(c) INTO cfg FROM beniyika_private.subscription_payment_config c WHERE singleton;
  SELECT to_jsonb(r) INTO q FROM beniyika_private.subscription_payment_requests r
    WHERE wash_id=w.id AND owner_id=auth.uid() AND status IN ('draft','pending') LIMIT 1;
  SELECT r.status INTO last_status FROM beniyika_private.subscription_payment_requests r
    WHERE wash_id=w.id AND owner_id=auth.uid() AND status IN ('approved','rejected')
    ORDER BY reviewed_at DESC NULLS LAST LIMIT 1;
  RETURN jsonb_build_object('config',cfg,'quote',q,'plan',w.subscription_plan,
    'paid_until',w.paid_subscription_ends_at,'trial_until',w.trial_ends_at,
    'status',w.subscription_status,'can_request',coalesce(w.is_active,true),'last_status',last_status);
END; $$;

CREATE OR REPLACE FUNCTION public.admin_subscription_config(
  p_monthly numeric,p_annual numeric,p_beneficiary text,p_iban text,p_support_phone text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
DECLARE v_iban text:=upper(regexp_replace(coalesce(p_iban,''),'\s+','','g'));
BEGIN
  IF auth.uid() IS NULL OR NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Admin required'; END IF;
  IF p_monthly IS NULL OR p_annual IS NULL OR p_monthly<=0 OR p_annual<=0
     OR p_monthly>9999999999.99 OR p_annual>9999999999.99
     OR p_monthly::text IN ('NaN','Infinity','-Infinity') OR p_annual::text IN ('NaN','Infinity','-Infinity')
     OR round(p_monthly,2)<>p_monthly OR round(p_annual,2)<>p_annual
     OR length(btrim(coalesce(p_beneficiary,''))) NOT BETWEEN 1 AND 200
     OR v_iban !~ '^TR[0-9]{24}$'
     OR mod((substring(v_iban,5)||'2927'||substring(v_iban,3,2))::numeric,97)<>1
     OR length(coalesce(p_support_phone,''))>40 THEN
    RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid subscription payment settings';
  END IF;
  INSERT INTO beniyika_private.subscription_payment_config(singleton,monthly_price,annual_price,beneficiary,iban,support_phone)
  VALUES(true,p_monthly,p_annual,btrim(p_beneficiary),v_iban,nullif(btrim(p_support_phone),''))
  ON CONFLICT(singleton) DO UPDATE SET monthly_price=excluded.monthly_price,
    annual_price=excluded.annual_price,beneficiary=excluded.beneficiary,iban=excluded.iban,
    support_phone=excluded.support_phone,updated_at=statement_timestamp();
END; $$;

CREATE OR REPLACE FUNCTION public.create_subscription_quote(p_wash_id uuid,p_plan text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
DECLARE w public.washes%ROWTYPE; c beniyika_private.subscription_payment_config%ROWTYPE;
 q beniyika_private.subscription_payment_requests%ROWTYPE;
BEGIN
  IF p_plan IS NULL OR p_plan NOT IN ('monthly','annual') THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid plan'; END IF;
  SELECT * INTO w FROM public.washes WHERE id=p_wash_id AND owner_id=auth.uid() FOR UPDATE;
  IF NOT FOUND OR auth.uid() IS NULL THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Owner required'; END IF;
  -- Legacy inactive rows conflate expiry and archival; do not solicit money
  -- until an administrator explicitly restores availability via existing UI.
  IF NOT coalesce(w.is_active,true) THEN RAISE EXCEPTION USING ERRCODE='55000',MESSAGE='Wash inactive; contact administrator'; END IF;
  SELECT * INTO q FROM beniyika_private.subscription_payment_requests WHERE wash_id=w.id AND status IN ('draft','pending') FOR UPDATE;
  IF FOUND THEN
    IF q.owner_id IS DISTINCT FROM auth.uid() THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Owner changed'; END IF;
    RETURN to_jsonb(q);
  END IF;
  SELECT * INTO c FROM beniyika_private.subscription_payment_config WHERE singleton;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='55000',MESSAGE='Subscription payment not configured'; END IF;
  INSERT INTO beniyika_private.subscription_payment_requests(wash_id,owner_id,wash_name,plan,amount,beneficiary,iban)
  VALUES(w.id,auth.uid(),coalesce(w.name,''),p_plan,
    CASE p_plan WHEN 'monthly' THEN c.monthly_price ELSE c.annual_price END,c.beneficiary,c.iban)
  RETURNING * INTO q;
  RETURN to_jsonb(q);
END; $$;

CREATE OR REPLACE FUNCTION public.discard_subscription_quote(p_quote_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
DECLARE v_wash uuid;
BEGIN
  SELECT wash_id INTO v_wash FROM beniyika_private.subscription_payment_requests WHERE id=p_quote_id AND owner_id=auth.uid();
  IF NOT FOUND OR auth.uid() IS NULL THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Owner required'; END IF;
  PERFORM 1 FROM public.washes WHERE id=v_wash AND owner_id=auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Owner required'; END IF;
  DELETE FROM beniyika_private.subscription_payment_requests WHERE id=p_quote_id AND status='draft' AND owner_id=auth.uid();
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='55000',MESSAGE='Submitted request cannot be discarded'; END IF;
END; $$;

CREATE OR REPLACE FUNCTION public.submit_subscription_transfer(p_quote_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
DECLARE v_wash uuid; q beniyika_private.subscription_payment_requests%ROWTYPE;
BEGIN
  SELECT wash_id INTO v_wash FROM beniyika_private.subscription_payment_requests WHERE id=p_quote_id AND owner_id=auth.uid();
  IF NOT FOUND OR auth.uid() IS NULL THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Owner required'; END IF;
  PERFORM 1 FROM public.washes WHERE id=v_wash AND owner_id=auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Owner required'; END IF;
  SELECT * INTO q FROM beniyika_private.subscription_payment_requests WHERE id=p_quote_id AND owner_id=auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Quote unavailable'; END IF;
  IF q.status='draft' THEN
    UPDATE beniyika_private.subscription_payment_requests SET status='pending',submitted_at=statement_timestamp()
    WHERE id=q.id RETURNING * INTO q;
  END IF;
  -- Repeated taps return the existing result, never another request.
  RETURN to_jsonb(q);
END; $$;

CREATE OR REPLACE FUNCTION public.get_admin_subscriptions()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=''
AS $$
DECLARE cfg jsonb; inbox jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Admin required'; END IF;
  SELECT to_jsonb(c) INTO cfg FROM beniyika_private.subscription_payment_config c WHERE singleton;
  SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY submitted_at),'[]'::jsonb) INTO inbox
  FROM beniyika_private.subscription_payment_requests r WHERE status='pending';
  RETURN jsonb_build_object('config',cfg,'requests',inbox);
END; $$;

CREATE OR REPLACE FUNCTION public.review_subscription_transfer(p_quote_id uuid,p_accept boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
DECLARE v_wash uuid; w public.washes%ROWTYPE; q beniyika_private.subscription_payment_requests%ROWTYPE; deadline timestamptz;
BEGIN
  IF auth.uid() IS NULL OR NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Admin required'; END IF;
  IF p_accept IS NULL THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Review decision required'; END IF;
  SELECT wash_id INTO v_wash FROM beniyika_private.subscription_payment_requests WHERE id=p_quote_id;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Request unavailable'; END IF;
  SELECT * INTO w FROM public.washes WHERE id=v_wash FOR UPDATE;
  SELECT * INTO q FROM beniyika_private.subscription_payment_requests WHERE id=p_quote_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Request unavailable'; END IF;
  IF q.status IN ('approved','rejected') THEN RETURN to_jsonb(q); END IF;
  IF q.status <> 'pending' THEN RAISE EXCEPTION USING ERRCODE='55000',MESSAGE='Transfer not submitted'; END IF;
  IF p_accept THEN
    IF w.id IS NULL OR w.owner_id IS DISTINCT FROM q.owner_id OR NOT coalesce(w.is_active,true) THEN
      RAISE EXCEPTION USING ERRCODE='55000',MESSAGE='Wash changed or inactive; resolve before activation';
    END IF;
    deadline := CASE WHEN w.subscription_status='active' AND w.paid_subscription_ends_at>statement_timestamp()
      THEN w.paid_subscription_ends_at ELSE statement_timestamp() END
      + CASE q.plan WHEN 'monthly' THEN interval '1 month' ELSE interval '1 year' END;
    UPDATE public.washes SET subscription_status='active',subscription_plan=q.plan,paid_subscription_ends_at=deadline WHERE id=w.id;
  END IF;
  UPDATE beniyika_private.subscription_payment_requests
    SET status=CASE WHEN p_accept THEN 'approved' ELSE 'rejected' END,
      reviewed_by=auth.uid(),reviewed_at=statement_timestamp(),activated_until=deadline
    WHERE id=q.id RETURNING * INTO q;
  RETURN to_jsonb(q);
END; $$;

REVOKE ALL ON FUNCTION public.get_owner_subscription(uuid),public.admin_subscription_config(numeric,numeric,text,text,text),
 public.create_subscription_quote(uuid,text),public.discard_subscription_quote(uuid),
 public.submit_subscription_transfer(uuid),public.get_admin_subscriptions(),public.review_subscription_transfer(uuid,boolean)
 FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_owner_subscription(uuid),public.admin_subscription_config(numeric,numeric,text,text,text),
 public.create_subscription_quote(uuid,text),public.discard_subscription_quote(uuid),
 public.submit_subscription_transfer(uuid),public.get_admin_subscriptions(),public.review_subscription_transfer(uuid,boolean)
 TO authenticated;

-- Keep existing API signatures and legacy active rows with null paid expiry.
-- New paid subscriptions stop accepting work and marketplace listing at expiry.
CREATE OR REPLACE FUNCTION public.require_wash_subscription()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  IF NOT EXISTS(SELECT 1 FROM public.washes w WHERE w.id=NEW.wash_id AND coalesce(w.is_active,true)
    AND ((w.subscription_status='active' AND (w.paid_subscription_ends_at IS NULL OR w.paid_subscription_ends_at>now()))
      OR (w.subscription_status='trial' AND w.trial_ends_at>now()))) THEN
    RAISE EXCEPTION 'subscription expired';
  END IF;
  RETURN NEW;
END; $$;
REVOKE ALL ON FUNCTION public.require_wash_subscription() FROM PUBLIC,anon,authenticated;

-- Private administration list and public marketplace with server-side expiry.
CREATE OR REPLACE FUNCTION public.get_admin_washes()
RETURNS TABLE (
  id uuid, name text, city text, phone text, logo_url text, is_open boolean,
  subscription_status text, subscription_plan text, trial_ends_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT w.id,w.name,w.city,w.phone,w.logo_url,w.is_open,
    CASE WHEN w.subscription_status='active' AND w.paid_subscription_ends_at<=statement_timestamp() THEN 'expired' ELSE w.subscription_status END,w.subscription_plan,w.trial_ends_at
  FROM public.washes w WHERE (SELECT public.is_admin())
  ORDER BY w.name,w.id;
$function$;
REVOKE ALL ON FUNCTION public.get_admin_washes() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_washes() TO authenticated;

CREATE OR REPLACE FUNCTION public.get_marketplace_washes(
  p_city text DEFAULT NULL,
  p_search text DEFAULT NULL,
  p_offset integer DEFAULT 0,
  p_limit integer DEFAULT 21
)
RETURNS TABLE (
  id uuid, name text, address text, city text, phone text, logo_url text,
  is_open boolean,is_busy boolean,rating numeric,rating_count integer,
  loyalty_offer text,loyalty_target integer,latitude double precision,longitude double precision
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT w.id,w.name,w.address,w.city,w.phone,w.logo_url,w.is_open,w.is_busy,
    w.rating,w.rating_count,w.loyalty_offer,w.loyalty_target,w.latitude,w.longitude
  FROM public.washes w
  WHERE coalesce(w.is_active,true)
    AND ((w.subscription_status='active' AND (w.paid_subscription_ends_at IS NULL OR w.paid_subscription_ends_at>statement_timestamp()))
      OR (w.subscription_status='trial' AND w.trial_ends_at>statement_timestamp()))
    AND (p_city IS NULL OR w.city ILIKE p_city)
    AND (p_search IS NULL OR w.name ILIKE '%' || p_search || '%')
  ORDER BY w.name,w.id
  LIMIT least(greatest(coalesce(p_limit,21),1),101)
  OFFSET greatest(coalesce(p_offset,0),0);
$function$;
REVOKE ALL ON FUNCTION public.get_marketplace_washes(text,text,integer,integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_marketplace_washes(text,text,integer,integer) TO authenticated;

-- Add the private dashboard endpoint before revoking direct column reads.
-- It never returns owner/staff PINs and checks ownership/membership server-side.
CREATE OR REPLACE FUNCTION public.get_owner_wash_dashboard(p_wash_id uuid DEFAULT NULL)
RETURNS TABLE (
  id uuid, name text, address text, city text, phone text, owner_id uuid,
  logo_url text, latitude double precision, longitude double precision,
  is_open boolean, is_busy boolean, staff_perms jsonb, subscription_plan text,
  subscription_status text, trial_ends_at timestamptz, loyalty_offer text,
  loyalty_target integer, custom_debt_msg text, custom_ready_msg text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT w.id, w.name, w.address, w.city, w.phone, w.owner_id,
    w.logo_url, w.latitude, w.longitude, w.is_open, w.is_busy,
    w.staff_perms, w.subscription_plan,
    CASE WHEN w.is_active IS FALSE THEN 'archived' WHEN w.subscription_status='active' AND w.paid_subscription_ends_at<=statement_timestamp() THEN 'expired' ELSE w.subscription_status END,
    w.trial_ends_at, w.loyalty_offer, w.loyalty_target, w.custom_debt_msg,
    w.custom_ready_msg
  FROM public.washes w
  WHERE (SELECT auth.uid()) IS NOT NULL
    AND (
      (p_wash_id IS NULL AND w.owner_id = (SELECT auth.uid()))
      OR (p_wash_id = w.id AND
        (w.owner_id = (SELECT auth.uid()) OR public.is_wash_staff(w.id)))
    );
$function$;
REVOKE ALL ON FUNCTION public.get_owner_wash_dashboard(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_owner_wash_dashboard(uuid) TO authenticated;

-- Proposed only: review and test before applying to production.
-- Keep the existing admin list RPC compatible with older deployed clients.
CREATE OR REPLACE FUNCTION public.get_admin_washes_with_activity()
RETURNS TABLE (
  id uuid, name text, city text, phone text, logo_url text, is_open boolean,
  subscription_status text, subscription_plan text, trial_ends_at timestamptz,
  is_active boolean
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $function$
  SELECT w.id, w.name, w.city, w.phone, w.logo_url, w.is_open,
    CASE WHEN w.subscription_status='active' AND w.paid_subscription_ends_at<=statement_timestamp() THEN 'expired' ELSE w.subscription_status END, w.subscription_plan, w.trial_ends_at,
    coalesce(w.is_active, true)
  FROM public.washes w
  WHERE (SELECT public.is_admin())
  ORDER BY w.name, w.id;
$function$;
REVOKE ALL ON FUNCTION public.get_admin_washes_with_activity() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_washes_with_activity() TO authenticated;

