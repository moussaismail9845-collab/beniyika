-- Phase 2: table RLS policies.

CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles p
    WHERE p.id = auth.uid()
      AND p.role = 'admin'
  );
$$;

CREATE OR REPLACE FUNCTION public.is_wash_owner(p_wash_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
  SELECT public.is_admin()
      OR EXISTS (
        SELECT 1
        FROM public.washes w
        WHERE w.id = p_wash_id
          AND w.owner_id = auth.uid()
      );
$$;

CREATE OR REPLACE FUNCTION public.is_wash_staff(p_wash_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.wash_staff ws
    WHERE ws.wash_id = p_wash_id
      AND COALESCE(
        (to_jsonb(ws)->>'profile_id')::uuid,
        (to_jsonb(ws)->>'user_id')::uuid,
        (to_jsonb(ws)->>'staff_id')::uuid
      ) = auth.uid()
  );
$$;

REVOKE ALL ON FUNCTION public.is_admin() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.is_wash_owner(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.is_wash_staff(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_wash_owner(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_wash_staff(uuid) TO authenticated;

DO $$
DECLARE
  r record;
  table_name text;
BEGIN
  FOREACH table_name IN ARRAY ARRAY[
    'wash_tickets',
    'washes',
    'wash_services',
    'vehicles',
    'profiles',
    'expenses',
    'daily_closings',
    'wash_offers',
    'wash_complaints',
    'wash_staff',
    'customer_favorites'
  ]
  LOOP
    FOR r IN
      SELECT policyname
      FROM pg_policies
      WHERE schemaname = 'public'
        AND tablename = table_name
    LOOP
      EXECUTE format(
        'DROP POLICY IF EXISTS %I ON public.%I',
        r.policyname,
        table_name
      );
    END LOOP;
  END LOOP;
END;
$$;

CREATE POLICY wash_tickets_public_insert
ON public.wash_tickets
FOR INSERT
TO anon, authenticated
WITH CHECK (
  status IN ('booked', 'waiting')
  AND (customer_id IS NULL OR customer_id = auth.uid())
  AND (created_by IS NULL OR created_by = auth.uid())
  AND payment_status IN ('paid', 'unpaid', 'free_loyalty')
);

CREATE POLICY wash_tickets_customer_select
ON public.wash_tickets
FOR SELECT
TO authenticated
USING (
  customer_id = auth.uid()
  OR public.is_wash_owner(wash_id)
  OR public.is_wash_staff(wash_id)
);

CREATE POLICY wash_tickets_owner_staff_all
ON public.wash_tickets
FOR ALL
TO authenticated
USING (
  public.is_wash_owner(wash_id)
  OR public.is_wash_staff(wash_id)
)
WITH CHECK (
  public.is_wash_owner(wash_id)
  OR public.is_wash_staff(wash_id)
);

CREATE POLICY washes_public_read_active
ON public.washes
FOR SELECT
TO anon, authenticated
USING (is_active = true);

CREATE POLICY washes_owner_admin_all
ON public.washes
FOR ALL
TO authenticated
USING (public.is_wash_owner(id))
WITH CHECK (public.is_wash_owner(id));

CREATE POLICY wash_services_public_read
ON public.wash_services
FOR SELECT
TO anon, authenticated
USING (true);

CREATE POLICY wash_services_owner_admin_manage
ON public.wash_services
FOR ALL
TO authenticated
USING (public.is_wash_owner(wash_id))
WITH CHECK (public.is_wash_owner(wash_id));

CREATE POLICY wash_offers_public_read
ON public.wash_offers
FOR SELECT
TO anon, authenticated
USING (true);

CREATE POLICY wash_offers_owner_admin_manage
ON public.wash_offers
FOR ALL
TO authenticated
USING (public.is_wash_owner(wash_id))
WITH CHECK (public.is_wash_owner(wash_id));

CREATE POLICY profiles_self_select
ON public.profiles
FOR SELECT
TO authenticated
USING (id = auth.uid() OR public.is_admin());

CREATE POLICY profiles_self_insert
ON public.profiles
FOR INSERT
TO authenticated
WITH CHECK (id = auth.uid());

CREATE POLICY profiles_self_update
ON public.profiles
FOR UPDATE
TO authenticated
USING (id = auth.uid())
WITH CHECK (id = auth.uid() AND role = (SELECT p.role FROM public.profiles p WHERE p.id = auth.uid()));

