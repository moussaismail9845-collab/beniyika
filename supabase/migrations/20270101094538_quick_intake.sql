-- Candidate only. Requires the workflow and cash migrations and the existing
-- guard_customer_booking + add_customer_pickup_fee triggers. Rehearse on staging.
SET LOCAL lock_timeout = '5s';
CREATE INDEX vehicle_lookup_by_wash ON public.vehicles
 (wash_id, (upper(regexp_replace(plate_number,'[[:space:]-]','','g'))) text_pattern_ops);
CREATE INDEX latest_delivered_by_plate ON public.wash_tickets
 (wash_id, upper(regexp_replace(plate_number,'[[:space:]-]','','g')),completed_at DESC NULLS LAST,created_at DESC,id DESC)
 WHERE status='delivered';
CREATE INDEX directory_last_update ON public.vehicles(wash_id,updated_at DESC,id);

CREATE OR REPLACE FUNCTION public.lookup_vehicle(p_wash_id uuid,p_plate text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
 k text:=upper(regexp_replace(p_plate,'[[:space:]-]','','g'));
 matches jsonb; recent record; suggestions jsonb; active boolean; estimate timestamptz;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT FROM public.washes WHERE id=p_wash_id AND
   (owner_id=auth.uid() OR public.is_wash_staff(id))) THEN RAISE EXCEPTION 'Team only' USING ERRCODE='42501'; END IF;
 IF coalesce(k,'')='' THEN RAISE EXCEPTION 'Plate required'; END IF;
 SELECT EXISTS(SELECT FROM public.wash_tickets WHERE wash_id=p_wash_id
   AND upper(regexp_replace(plate_number,'[[:space:]-]','','g'))=k
   AND status IN ('waiting','washing','ready')) INTO active;
 SELECT jsonb_agg(jsonb_build_object('plate_number',plate_number,'car_brand',car_brand,'car_model',car_model,
   'customer_name',customer_name,'customer_phone',customer_phone,'loyalty_points',loyalty_points,
   'total_debt',CASE WHEN beniyika_private.view_cash(p_wash_id) THEN total_debt END))
 INTO matches FROM public.vehicles WHERE wash_id=p_wash_id
 AND upper(regexp_replace(plate_number,'[[:space:]-]','','g'))=k;
 IF jsonb_array_length(matches)>1 THEN RAISE EXCEPTION 'Ambiguous plate'; END IF;
 IF matches IS NOT NULL THEN
   SELECT car_size,service_name,service_names INTO recent
   FROM public.wash_tickets WHERE wash_id=p_wash_id AND status='delivered'
   AND upper(regexp_replace(plate_number,'[[:space:]-]','','g'))=k
   ORDER BY completed_at DESC NULLS LAST,created_at DESC,id DESC LIMIT 1;
   -- Do not collapse a multi-service booking to a single item or reuse the old price.
   IF FOUND AND coalesce(cardinality(recent.service_names),0)<=1 THEN
     matches:=jsonb_build_array((matches->0)||jsonb_build_object(
       'last_size',recent.car_size,'last_service',coalesce(recent.service_names[1],recent.service_name)));
   END IF;
 ELSIF NOT active AND k ~ '^[A-Z0-9]{2,12}$' THEN
   SELECT jsonb_agg(p.plate_number) INTO suggestions FROM (
     SELECT plate_number FROM public.vehicles WHERE wash_id=p_wash_id
      AND upper(regexp_replace(plate_number,'[[:space:]-]','','g')) LIKE k||'%'
      ORDER BY updated_at DESC,id LIMIT 4) p;
 END IF;
 IF active THEN
   SELECT t.started_at + m.duration INTO estimate FROM public.wash_tickets t
   CROSS JOIN LATERAL (
     SELECT percentile_cont(0.5) WITHIN GROUP (ORDER BY sample.elapsed) AS duration FROM (
       SELECT h.ready_at-h.started_at AS elapsed FROM public.wash_tickets h
       WHERE h.wash_id=t.wash_id AND h.status='delivered' AND h.service_name=t.service_name
         AND h.car_size=t.car_size AND h.ready_at>h.started_at AND h.ready_at-h.started_at<=interval '5 hours'
       ORDER BY h.completed_at DESC NULLS LAST LIMIT 25
     ) sample HAVING count(*)>=3
   ) m WHERE t.wash_id=p_wash_id AND t.status='washing'
     AND upper(regexp_replace(t.plate_number,'[[:space:]-]','','g'))=k;
 END IF;
 RETURN jsonb_build_object('vehicle',matches->0,'active',active,'estimated_ready_at',estimate,
   'suggestions',coalesce(suggestions,'[]'::jsonb));
END $$;

-- Deliberately scoped to the owner. Staff can use only the lookup above.
CREATE FUNCTION public.vehicle_directory(p_wash uuid,p_query text,p_offset int) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE q text:=upper(regexp_replace(coalesce(p_query,''),'[[:space:]-]','','g'));
BEGIN
 IF NOT EXISTS(SELECT FROM public.washes WHERE id=p_wash AND owner_id=auth.uid()) THEN
   RAISE EXCEPTION 'Owner only' USING ERRCODE='42501'; END IF;
 RETURN coalesce((SELECT jsonb_agg(to_jsonb(v)) FROM (
  SELECT plate_number,customer_phone,customer_name,total_debt,loyalty_points
  FROM public.vehicles WHERE wash_id=p_wash AND (q='' OR
   strpos(upper(regexp_replace(plate_number,'[[:space:]-]','','g')),q)>0 OR
   strpos(upper(regexp_replace(customer_name,'[[:space:]-]','','g')),q)>0 OR
   strpos(regexp_replace(customer_phone,'[[:space:]-]','','g'),q)>0)
  ORDER BY updated_at DESC,id LIMIT 31 OFFSET greatest(p_offset,0)) v),'[]'::jsonb);
END $$;
REVOKE ALL ON FUNCTION public.vehicle_directory(uuid,text,int),public.lookup_vehicle(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.vehicle_directory(uuid,text,int),public.lookup_vehicle(uuid,text) TO authenticated;

CREATE FUNCTION public.vehicle_visits(p_wash uuid,p_plate text,p_offset int) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NOT EXISTS(SELECT FROM public.washes WHERE id=p_wash AND owner_id=auth.uid()) THEN
   RAISE EXCEPTION 'Owner only' USING ERRCODE='42501'; END IF;
 RETURN coalesce((SELECT jsonb_agg(to_jsonb(v)) FROM (
  SELECT completed_at,service_name,price,payment_method FROM public.wash_tickets
  WHERE wash_id=p_wash AND status='delivered' AND
    upper(regexp_replace(plate_number,'[[:space:]-]','','g'))=upper(regexp_replace(p_plate,'[[:space:]-]','','g'))
  ORDER BY completed_at DESC NULLS LAST,created_at DESC,id DESC LIMIT 11 OFFSET greatest(p_offset,0)) v),'[]'::jsonb);
END $$;
REVOKE ALL ON FUNCTION public.vehicle_visits(uuid,text,int) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.vehicle_visits(uuid,text,int) TO authenticated;

-- Existing permissive policies still apply. Staff without cash permission
-- must use the redacted lookup, including when opening ticket details.
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicle_cash_scope ON public.vehicles AS RESTRICTIVE FOR SELECT TO authenticated
 USING (NOT public.is_wash_staff(wash_id) OR beniyika_private.view_cash(wash_id));

CREATE INDEX wash_recent_durations ON public.wash_tickets
 (wash_id,service_name,car_size,completed_at DESC NULLS LAST) WHERE status='delivered';

-- Public URL identifies a wash, never a customer or a session. Only authenticated
-- customers can open the same projection used by the booking form.
CREATE FUNCTION public.booking_by_link(p_wash uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT jsonb_build_object('id',w.id,'name',w.name,'address',w.address,'city',w.city,'phone',w.phone,
 'logo_url',w.logo_url,'is_open',w.is_open,'is_busy',w.is_busy,'rating',w.rating,'rating_count',w.rating_count,
 'loyalty_offer',w.loyalty_offer,'loyalty_target',w.loyalty_target,'latitude',coalesce(w.latitude,w.lat),
 'longitude',coalesce(w.longitude,w.lng),'working_hours',w.working_hours,'slot_minutes',w.slot_minutes)
 FROM public.washes w WHERE w.id=p_wash AND auth.uid() IS NOT NULL AND coalesce(w.is_active,true)
 AND ((w.subscription_status='active' AND (w.paid_subscription_ends_at IS NULL OR w.paid_subscription_ends_at>now()))
 OR (w.subscription_status='trial' AND w.trial_ends_at>now()))
$$;
REVOKE ALL ON FUNCTION public.booking_by_link(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.booking_by_link(uuid) TO authenticated;
