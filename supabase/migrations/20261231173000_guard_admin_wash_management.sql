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
    w.subscription_status, w.subscription_plan, w.trial_ends_at,
    coalesce(w.is_active, true)
  FROM public.washes w
  WHERE (SELECT public.is_admin())
  ORDER BY w.name, w.id;
$function$;
REVOKE ALL ON FUNCTION public.get_admin_washes_with_activity() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_washes_with_activity() TO authenticated;

-- No direct browser DELETE: enforce the same safeguards even for admin clients.
REVOKE DELETE ON public.washes FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_manage_wash(
  p_wash_id uuid, p_expected_name text, p_action text
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_name text;
  v_ref record;
  v_related boolean;
BEGIN
  IF auth.uid() IS NULL OR NOT coalesce(public.is_admin(), false) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Admin permission required';
  END IF;
  IF p_action IS NULL OR p_action NOT IN ('archive', 'restore', 'delete') THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid wash action';
  END IF;

  -- Lock the exact parent row before checking related records. Concurrent FK
  -- inserts must take a conflicting KEY SHARE lock and cannot sneak in.
  SELECT w.name INTO v_name FROM public.washes w
    WHERE w.id = p_wash_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN 'not_found';
  END IF;
  IF v_name IS DISTINCT FROM p_expected_name THEN
    RETURN 'changed';
  END IF;

  IF p_action = 'archive' THEN
    UPDATE public.washes SET is_active = false, is_open = false
      WHERE id = p_wash_id;
    RETURN 'archived';
  ELSIF p_action = 'restore' THEN
    -- Leave subscription state and opening hours unchanged; an expired
    -- subscription remains expired. Reopen explicitly through existing controls.
    UPDATE public.washes SET is_active = true WHERE id = p_wash_id;
    RETURN 'restored';
  END IF;

  -- Live schema has nine ON DELETE CASCADE references (tickets, expenses,
  -- closings, vehicles, staff, complaints, favorites, services, offers).
  -- Inspect *all* current inbound FKs to fail closed on future schema changes.
  FOR v_ref IN
    SELECT n.nspname, t.relname, a.attname,
      cardinality(c.conkey) AS reference_column_count,
      target.attname AS target_column
    FROM pg_catalog.pg_constraint c
    JOIN pg_catalog.pg_class t ON t.oid = c.conrelid
    JOIN pg_catalog.pg_namespace n ON n.oid = t.relnamespace
    JOIN pg_catalog.pg_attribute a
      ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
    JOIN pg_catalog.pg_attribute target
      ON target.attrelid = c.confrelid AND target.attnum = c.confkey[1]
    WHERE c.contype = 'f' AND c.confrelid = 'public.washes'::regclass
  LOOP
    IF v_ref.reference_column_count <> 1 OR v_ref.target_column <> 'id' THEN
      RETURN 'related_records';
    END IF;
    EXECUTE format('SELECT EXISTS (SELECT 1 FROM %I.%I WHERE %I = $1)',
      v_ref.nspname, v_ref.relname, v_ref.attname)
      INTO v_related USING p_wash_id;
    IF v_related THEN
      RETURN 'related_records';
    END IF;
  END LOOP;

  -- Also fail closed if a future table stores a wash_id without an FK.
  FOR v_ref IN
    SELECT n.nspname, t.relname
    FROM pg_catalog.pg_class t
    JOIN pg_catalog.pg_namespace n ON n.oid = t.relnamespace
    JOIN pg_catalog.pg_attribute a ON a.attrelid = t.oid
    WHERE n.nspname = 'public' AND t.relkind IN ('r', 'p')
      AND a.attname = 'wash_id' AND NOT a.attisdropped
      AND NOT EXISTS (
        SELECT 1 FROM pg_catalog.pg_constraint c
        WHERE c.contype = 'f' AND c.conrelid = t.oid
          AND c.confrelid = 'public.washes'::regclass
          AND a.attnum = ANY(c.conkey)
      )
  LOOP
    RETURN 'related_records';
  END LOOP;

  DELETE FROM public.washes WHERE id = p_wash_id;
  RETURN 'deleted';
END;
$function$;
REVOKE ALL ON FUNCTION public.admin_manage_wash(uuid,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_manage_wash(uuid,text,text) TO authenticated;
