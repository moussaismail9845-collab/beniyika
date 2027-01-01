-- Review only. Depends on PR44. Historical collections without a timestamp
-- retain their old reporting date; never infer a settlement from deployment time.
ALTER TABLE public.wash_tickets ADD COLUMN IF NOT EXISTS debt_collected_at timestamptz;

CREATE FUNCTION beniyika_private.view_cash(w uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT EXISTS(SELECT FROM public.washes WHERE id=w AND
  (owner_id=auth.uid() OR (public.is_wash_staff(w) AND staff_perms->>'can_view_cash'='true')))
$$;
REVOKE ALL ON FUNCTION beniyika_private.view_cash(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION beniyika_private.view_cash(uuid) TO authenticated;
CREATE POLICY closed_ticket_visibility ON public.wash_tickets AS RESTRICTIVE
 FOR SELECT TO authenticated USING (status <> 'delivered' OR customer_id=auth.uid()
 OR beniyika_private.view_cash(wash_id) OR public.is_admin());

CREATE FUNCTION beniyika_private.cash_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE w uuid; d date; a timestamptz; b timestamptz; totals record; spent numeric;
BEGIN
 w:=CASE WHEN TG_OP='DELETE' THEN OLD.wash_id ELSE NEW.wash_id END;
 IF TG_OP='UPDATE' AND NEW.wash_id IS DISTINCT FROM OLD.wash_id THEN
  RAISE EXCEPTION 'Wash cannot be changed';
 END IF;
 -- Serialize close against ticket/expense writes across devices.
 PERFORM pg_advisory_xact_lock(hashtextextended('cash:'||w::text,0));
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 IF TG_TABLE_NAME='expenses' THEN
  IF NEW.amount IS NULL OR NEW.amount<=0 OR NEW.amount::text IN ('NaN','Infinity','-Infinity')
     OR round(NEW.amount,2)<>NEW.amount OR nullif(btrim(NEW.title),'') IS NULL THEN
    RAISE EXCEPTION 'Invalid expense';
  END IF;
 ELSIF TG_TABLE_NAME='wash_tickets' THEN
  IF TG_OP='INSERT' THEN NEW.debt_collected_at:=NULL;
  ELSE
   NEW.debt_collected_at:=OLD.debt_collected_at;
   IF OLD.status='delivered' AND (NEW.payment_status,NEW.payment_method,NEW.price,NEW.completed_at,NEW.status)
      IS DISTINCT FROM (OLD.payment_status,OLD.payment_method,OLD.price,OLD.completed_at,OLD.status) THEN
    IF NOT EXISTS(SELECT FROM public.washes WHERE id=w AND owner_id=auth.uid())
       OR OLD.payment_method IS DISTINCT FROM 'debt' OR OLD.payment_status IS DISTINCT FROM 'unpaid'
       OR NEW.payment_method IS NULL OR NEW.payment_method NOT IN ('cash','card')
       OR NEW.payment_status IS DISTINCT FROM 'paid' OR NEW.status IS DISTINCT FROM OLD.status
       OR NEW.price IS DISTINCT FROM OLD.price OR NEW.completed_at IS DISTINCT FROM OLD.completed_at THEN
      RAISE EXCEPTION 'Invalid settlement' USING ERRCODE='42501';
    END IF;
    NEW.debt_collected_at:=clock_timestamp();
   END IF;
  END IF;
 ELSE
  IF NOT EXISTS(SELECT FROM public.washes WHERE id=w AND owner_id=auth.uid()) THEN
   RAISE EXCEPTION 'Owner required' USING ERRCODE='42501';
  END IF;
  NEW.closed_at:=clock_timestamp();
  d:=(NEW.closed_at AT TIME ZONE 'Europe/Istanbul')::date;
  a:=d::timestamp AT TIME ZONE 'Europe/Istanbul'; b:=a+interval '24 hours';
  SELECT count(*) FILTER(WHERE sold) AS cars,
    coalesce(sum(price) FILTER(WHERE paid AND payment_method='cash'),0) AS cash,
    coalesce(sum(price) FILTER(WHERE paid AND payment_method='card'),0) AS card,
    coalesce(sum(price) FILTER(WHERE sold AND ((payment_method='debt' AND payment_status IS DISTINCT FROM 'paid') OR debt_collected_at>=b)),0) AS debt
    INTO totals FROM (
     SELECT price,payment_method,payment_status,debt_collected_at,
      coalesce(completed_at,created_at)>=a AND coalesce(completed_at,created_at)<b AS sold,
      payment_status IS DISTINCT FROM 'unpaid' AND coalesce(debt_collected_at,completed_at,created_at)>=a AND coalesce(debt_collected_at,completed_at,created_at)<b AS paid
     FROM public.wash_tickets WHERE wash_id=w AND status='delivered'
    ) t;
  SELECT coalesce(sum(amount),0) INTO spent FROM public.expenses WHERE wash_id=w AND created_at>=a AND created_at<b;
  IF (NEW.closing_day,NEW.cars_count,NEW.total_cash,NEW.total_card,NEW.total_debt,NEW.total_expenses)
    IS DISTINCT FROM (d,totals.cars::integer,totals.cash,totals.card,totals.debt,spent) THEN
    RAISE EXCEPTION 'CASH_CHANGED' USING ERRCODE='P0001';
  END IF;
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION beniyika_private.cash_guard() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER cash_ticket BEFORE INSERT OR UPDATE OR DELETE ON public.wash_tickets FOR EACH ROW EXECUTE FUNCTION beniyika_private.cash_guard();
CREATE TRIGGER cash_expense BEFORE INSERT OR UPDATE OR DELETE ON public.expenses FOR EACH ROW EXECUTE FUNCTION beniyika_private.cash_guard();
CREATE TRIGGER cash_closing BEFORE INSERT ON public.daily_closings FOR EACH ROW EXECUTE FUNCTION beniyika_private.cash_guard();
REVOKE UPDATE,DELETE ON public.daily_closings FROM anon,authenticated;

-- Preserve original display plates, reject ambiguous active duplicates before migration.
CREATE UNIQUE INDEX wash_active_normalized_plate ON public.wash_tickets
 (wash_id,upper(regexp_replace(plate_number,'[[:space:]-]','','g')))
 WHERE status IN ('waiting','washing','ready');
