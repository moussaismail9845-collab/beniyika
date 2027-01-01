ALTER TABLE public.wash_tickets ADD COLUMN visit_accepted_at timestamptz;
CREATE FUNCTION public.accept_visit(p_ticket uuid,p_when timestamptz)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 UPDATE public.wash_tickets t SET visit_accepted_at=statement_timestamp()
 WHERE t.id=p_ticket AND t.status='booked' AND t.scheduled_time=p_when AND t.visit_accepted_at IS NULL
 AND EXISTS(SELECT 1 FROM public.washes w WHERE w.id=t.wash_id AND
  (w.owner_id=auth.uid() OR public.is_wash_staff(w.id)));
 IF NOT FOUND THEN RAISE EXCEPTION 'Appointment changed or unavailable'; END IF;
END $$;
REVOKE ALL ON FUNCTION public.accept_visit(uuid,timestamptz) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.accept_visit(uuid,timestamptz) TO authenticated;

-- Optional daily opening window in Turkey time. Preserve free-text hours
-- for sites which have not enabled automatic capacity checks.
ALTER TABLE public.washes ADD COLUMN slot_minutes integer, ADD COLUMN slot_capacity integer,
 ADD CONSTRAINT valid_slot_settings CHECK ((slot_minutes IS NULL AND slot_capacity IS NULL) OR
 (slot_minutes IS NOT NULL AND slot_capacity IS NOT NULL AND slot_minutes BETWEEN 5 AND 480
 AND slot_capacity BETWEEN 1 AND 100 AND working_hours IS NOT NULL
 AND working_hours ~ '^([01][0-9]|2[0-3]):[0-5][0-9]-([01][0-9]|2[0-3]):[0-5][0-9]$'
 AND left(working_hours,5)<right(working_hours,5)
 AND right(working_hours,5)::time-left(working_hours,5)::time >= make_interval(mins=>slot_minutes)));
GRANT SELECT(slot_minutes,slot_capacity) ON public.washes TO authenticated;
CREATE INDEX booked_slot_lookup ON public.wash_tickets(wash_id,scheduled_time) WHERE status='booked';

CREATE FUNCTION public.available_visit_times(p_wash uuid,p_day date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE w public.washes%ROWTYPE; duration interval; result jsonb;
BEGIN
 SELECT * INTO w FROM public.washes WHERE id=p_wash AND auth.uid() IS NOT NULL
  AND is_open AND coalesce(is_active,true)
  AND ((subscription_status='active' AND (paid_subscription_ends_at IS NULL OR paid_subscription_ends_at>now()))
      OR (subscription_status='trial' AND trial_ends_at>now()));
 IF NOT FOUND THEN RETURN '[]'::jsonb; END IF;
 IF w.slot_minutes IS NULL THEN RETURN NULL; END IF;
 duration:=make_interval(mins=>w.slot_minutes);
 SELECT coalesce(jsonb_agg(s ORDER BY s),'[]'::jsonb) INTO result FROM generate_series(
  (p_day+left(w.working_hours,5)::time) AT TIME ZONE 'Europe/Istanbul',
  ((p_day+right(w.working_hours,5)::time) AT TIME ZONE 'Europe/Istanbul')-duration,duration) AS times(s)
 WHERE s>now() AND s<=now()+interval '91 days' AND
 (SELECT count(*) FROM public.wash_tickets WHERE wash_id=w.id AND status='booked' AND scheduled_time>=s AND scheduled_time<s+duration)<w.slot_capacity;
 RETURN result;
END $$;
REVOKE ALL ON FUNCTION public.available_visit_times(uuid,date) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.available_visit_times(uuid,date) TO authenticated;

CREATE FUNCTION beniyika_private.check_slot() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE w public.washes%ROWTYPE; moment timestamp; duration interval;
BEGIN
 IF NEW.status IS DISTINCT FROM 'booked' THEN RETURN NEW; END IF;
 SELECT * INTO w FROM public.washes
 WHERE id=NEW.wash_id AND coalesce(is_active,true)
 AND ((subscription_status='active' AND (paid_subscription_ends_at IS NULL OR paid_subscription_ends_at>now()))
      OR (subscription_status='trial' AND trial_ends_at>now()))
 FOR SHARE;
 IF NOT FOUND OR w.is_open IS NOT TRUE OR NEW.scheduled_time IS NULL OR NEW.scheduled_time<=now()
  OR NEW.scheduled_time>now()+interval '91 days' THEN RAISE EXCEPTION 'VISIT_UNAVAILABLE'; END IF;
 IF nullif(btrim(NEW.pickup_address),'') IS NOT NULL AND
 (length(btrim(NEW.pickup_address))<5 OR length(regexp_replace(coalesce(NEW.customer_phone,''),'[^0-9]','','g')) NOT BETWEEN 8 AND 15)
 THEN RAISE EXCEPTION 'Invalid pickup contact'; END IF;
 NEW.visit_accepted_at:=NULL;
 IF w.slot_minutes IS NULL THEN RETURN NEW; END IF;
 NEW.visit_accepted_at:=statement_timestamp();
 moment:=NEW.scheduled_time AT TIME ZONE 'Europe/Istanbul';
 duration:=make_interval(mins=>w.slot_minutes);
 IF moment::time<left(w.working_hours,5)::time OR moment+duration>moment::date+right(w.working_hours,5)::time
   OR mod(extract(epoch FROM (moment::time-left(w.working_hours,5)::time)),60*w.slot_minutes)<>0
   OR (SELECT count(*) FROM public.wash_tickets WHERE wash_id=w.id AND id IS DISTINCT FROM NEW.id AND status='booked'
    AND scheduled_time>=NEW.scheduled_time AND scheduled_time<NEW.scheduled_time+duration)>=w.slot_capacity
 THEN RAISE EXCEPTION 'VISIT_UNAVAILABLE'; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION beniyika_private.check_slot() FROM PUBLIC,anon,authenticated;
-- cash_ticket takes the same transaction lock for all writes to one wash first.
CREATE TRIGGER zz_visit_capacity BEFORE INSERT OR UPDATE OF scheduled_time,status ON public.wash_tickets
FOR EACH ROW EXECUTE FUNCTION beniyika_private.check_slot();
-- Proposed, after 44 and cash_and_access. No changes to existing RPC signatures.
CREATE FUNCTION public.admin_wash_page() RETURNS TABLE (
 id uuid,name text,city text,address text,phone text,logo_url text,is_open boolean,
 subscription_status text,subscription_plan text,trial_ends_at timestamptz,
 paid_subscription_ends_at timestamptz,is_active boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT w.id,w.name,w.city,w.address,w.phone,w.logo_url,w.is_open,
 CASE WHEN (w.subscription_status='active' AND w.paid_subscription_ends_at<=now())
 OR (w.subscription_status='trial' AND w.trial_ends_at<=now()) THEN 'expired' ELSE w.subscription_status END,
 w.subscription_plan,w.trial_ends_at,w.paid_subscription_ends_at,coalesce(w.is_active,true)
 FROM public.washes w WHERE (SELECT public.is_admin()) ORDER BY w.name,w.id
$$;

CREATE FUNCTION public.browse_washes(p_city text,p_search text,p_offset integer,p_limit integer,
 p_lat double precision DEFAULT NULL,p_lng double precision DEFAULT NULL)
RETURNS TABLE (id uuid,name text,address text,city text,phone text,logo_url text,
 is_open boolean,is_busy boolean,rating numeric,rating_count integer,loyalty_offer text,
 loyalty_target integer,latitude double precision,longitude double precision,working_hours text,slot_minutes integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 WITH places AS (
 SELECT w.*,coalesce(w.latitude,w.lat) AS y,coalesce(w.longitude,w.lng) AS x
 FROM public.washes w WHERE auth.uid() IS NOT NULL AND coalesce(w.is_active,true)
 AND ((w.subscription_status='active' AND (w.paid_subscription_ends_at IS NULL OR w.paid_subscription_ends_at>now()))
 OR (w.subscription_status='trial' AND w.trial_ends_at>now()))
 AND (p_city IS NULL OR lower(w.city)=lower(p_city))
 AND (p_search IS NULL OR w.name ILIKE '%'||p_search||'%'))
 SELECT w.id,w.name,w.address,w.city,w.phone,w.logo_url,w.is_open,w.is_busy,w.rating,w.rating_count,
 w.loyalty_offer,w.loyalty_target,w.y,w.x,w.working_hours,w.slot_minutes FROM places w
 ORDER BY CASE WHEN w.y BETWEEN -90 AND 90 AND w.x BETWEEN -180 AND 180 AND (w.y<>0 OR w.x<>0) THEN
  sin(radians(p_lat))*sin(radians(w.y))+cos(radians(p_lat))*cos(radians(w.y))*cos(radians(w.x-p_lng)) END
 DESC NULLS LAST,w.name,w.id LIMIT least(greatest(p_limit,1),101) OFFSET greatest(p_offset,0)
$$;

CREATE FUNCTION public.change_my_visit(p_ticket uuid,p_cancel boolean,p_when timestamptz DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE t public.wash_tickets%ROWTYPE;
BEGIN
 SELECT * INTO t FROM public.wash_tickets WHERE id=p_ticket AND customer_id=auth.uid() AND status='booked' AND is_appointment FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Booking unavailable' USING ERRCODE='42501'; END IF;
 IF p_cancel THEN UPDATE public.wash_tickets SET status='cancelled' WHERE id=t.id;
 ELSE
  IF p_when IS NULL OR p_when<=now() OR p_when>now()+interval '91 days'
   OR NOT EXISTS(SELECT FROM public.washes WHERE id=t.wash_id AND is_open AND coalesce(is_active,true) AND
    ((subscription_status='active' AND (paid_subscription_ends_at IS NULL OR paid_subscription_ends_at>now())) OR
    (subscription_status='trial' AND trial_ends_at>now()))) THEN RAISE EXCEPTION 'Booking unavailable'; END IF;
  UPDATE public.wash_tickets SET scheduled_time=p_when,pickup_end_time=p_when+(t.pickup_end_time-t.scheduled_time)
    WHERE id=t.id;
 END IF;
END $$;

CREATE FUNCTION public.save_wash_profile(p_wash_id uuid,p_fields jsonb,p_owner_pin text,p_staff_pin text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v public.washes%ROWTYPE;
BEGIN
 SELECT * INTO v FROM public.washes WHERE id=p_wash_id AND owner_id=auth.uid() FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Owner required' USING ERRCODE='42501'; END IF;
 v:=jsonb_populate_record(v,p_fields);
 IF nullif(trim(v.name),'') IS NULL OR v.latitude NOT BETWEEN -90 AND 90 OR v.longitude NOT BETWEEN -180 AND 180
   OR (v.staff_perms IS NOT NULL AND jsonb_typeof(v.staff_perms)<>'object') THEN RAISE EXCEPTION 'Invalid wash'; END IF;
 UPDATE public.washes SET name=v.name,phone=v.phone,city=v.city,address=v.address,latitude=v.latitude,longitude=v.longitude,
 is_open=v.is_open,is_busy=v.is_busy,staff_perms=v.staff_perms,custom_ready_msg=v.custom_ready_msg,
 custom_debt_msg=v.custom_debt_msg,loyalty_target=v.loyalty_target,loyalty_offer=v.loyalty_offer,logo_url=v.logo_url,
 working_hours=v.working_hours,slot_minutes=v.slot_minutes,slot_capacity=v.slot_capacity WHERE id=p_wash_id;
 PERFORM public.update_wash_pins(p_wash_id,p_owner_pin,p_staff_pin);
END $$;

CREATE FUNCTION public.lookup_vehicle(p_wash_id uuid,p_plate text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE k text:=upper(regexp_replace(p_plate,'[[:space:]-]','','g')); matches jsonb;
BEGIN
 IF NOT EXISTS(SELECT FROM public.washes WHERE id=p_wash_id AND
   (owner_id=auth.uid() OR public.is_wash_staff(id))) THEN RAISE EXCEPTION 'Team only' USING ERRCODE='42501'; END IF;
 SELECT jsonb_agg(jsonb_build_object('plate_number',plate_number,'car_brand',car_brand,'car_model',car_model,
 'customer_name',customer_name,'customer_phone',customer_phone,'loyalty_points',loyalty_points,
 'total_debt',CASE WHEN beniyika_private.view_cash(p_wash_id) THEN total_debt END)) INTO matches
 FROM public.vehicles WHERE wash_id=p_wash_id AND upper(regexp_replace(plate_number,'[[:space:]-]','','g'))=k;
 IF jsonb_array_length(matches)>1 THEN RAISE EXCEPTION 'Ambiguous plate'; END IF;
 RETURN jsonb_build_object('vehicle',matches->0,'active',EXISTS(SELECT FROM public.wash_tickets WHERE wash_id=p_wash_id
  AND upper(regexp_replace(plate_number,'[[:space:]-]','','g'))=k AND status IN ('waiting','washing','ready')));
END $$;
REVOKE ALL ON FUNCTION public.lookup_vehicle(uuid,text),public.change_my_visit(uuid,boolean,timestamptz),
 public.save_wash_profile(uuid,jsonb,text,text),public.admin_wash_page(),
 public.browse_washes(text,text,integer,integer,double precision,double precision) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.lookup_vehicle(uuid,text),public.change_my_visit(uuid,boolean,timestamptz),
 public.save_wash_profile(uuid,jsonb,text,text),public.admin_wash_page(),
 public.browse_washes(text,text,integer,integer,double precision,double precision) TO authenticated;

-- Reconcile queued walk-ins with the existing display plate on reconnect.
-- Only team actions can resolve a historical plate, never customer inserts.
CREATE FUNCTION beniyika_private.match_walk_in_plate() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE stored_plate text;
BEGIN
 IF NEW.status IN ('waiting','washing','ready') AND NEW.plate_number IS NOT NULL AND
   EXISTS(SELECT FROM public.washes WHERE id=NEW.wash_id AND
     (owner_id=auth.uid() OR public.is_wash_staff(id))) THEN
  SELECT (SELECT plate_number FROM public.vehicles WHERE wash_id=NEW.wash_id AND
    upper(regexp_replace(plate_number,'[[:space:]-]','','g')) =
    upper(regexp_replace(NEW.plate_number,'[[:space:]-]','','g'))) INTO stored_plate;
  NEW.plate_number:=coalesce(stored_plate,NEW.plate_number);
 END IF;
 RETURN NEW;
EXCEPTION WHEN cardinality_violation THEN RAISE EXCEPTION 'Ambiguous plate';
END $$;
REVOKE ALL ON FUNCTION beniyika_private.match_walk_in_plate() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER match_walk_in_plate BEFORE INSERT OR UPDATE OF plate_number,status ON public.wash_tickets
FOR EACH ROW EXECUTE FUNCTION beniyika_private.match_walk_in_plate();
