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
    w.subscription_status,w.subscription_plan,w.trial_ends_at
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
    AND (w.subscription_status='active'
      OR (w.subscription_status='trial' AND w.trial_ends_at>statement_timestamp()))
    AND (p_city IS NULL OR w.city ILIKE p_city)
    AND (p_search IS NULL OR w.name ILIKE '%' || p_search || '%')
  ORDER BY w.name,w.id
  LIMIT least(greatest(coalesce(p_limit,21),1),101)
  OFFSET greatest(coalesce(p_offset,0),0);
$function$;
REVOKE ALL ON FUNCTION public.get_marketplace_washes(text,text,integer,integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_marketplace_washes(text,text,integer,integer) TO authenticated;
