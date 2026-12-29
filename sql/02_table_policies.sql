-- ============================================================
-- 02_table_policies.sql
-- مزامنة مع الإنتاج — 2026-12-29
-- 24 سياسة على 11 جدولاً
-- ============================================================

-- ────────── customer_favorites ──────────
CREATE POLICY f_own ON public.customer_favorites
  FOR ALL TO authenticated
  USING (customer_id = auth.uid())
  WITH CHECK (customer_id = auth.uid());

-- ────────── daily_closings ──────────
CREATE POLICY d_owner ON public.daily_closings
  FOR ALL TO authenticated
  USING (is_wash_owner(wash_id))
  WITH CHECK (is_wash_owner(wash_id));

-- ────────── expenses ──────────
CREATE POLICY e_owner ON public.expenses
  FOR ALL TO authenticated
  USING (is_wash_owner(wash_id))
  WITH CHECK (is_wash_owner(wash_id));

-- ────────── profiles ──────────
CREATE POLICY p_insert ON public.profiles
  FOR INSERT TO authenticated
  WITH CHECK (id = auth.uid() AND role = ANY (ARRAY['customer','owner']));

CREATE POLICY p_read ON public.profiles
  FOR SELECT TO authenticated
  USING (id = auth.uid() OR is_admin());

CREATE POLICY p_update ON public.profiles
  FOR UPDATE TO authenticated
  USING (id = auth.uid())
  WITH CHECK (id = auth.uid() AND role = my_role());

-- ────────── vehicles ──────────
CREATE POLICY v_team ON public.vehicles
  FOR ALL TO authenticated
  USING (is_wash_owner(wash_id) OR is_wash_staff(wash_id))
  WITH CHECK (is_wash_owner(wash_id) OR is_wash_staff(wash_id));

-- ────────── wash_complaints ──────────
CREATE POLICY c_admin ON public.wash_complaints
  FOR ALL TO authenticated
  USING (is_admin())
  WITH CHECK (is_admin());

CREATE POLICY c_create ON public.wash_complaints
  FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid() AND status = 'open');

CREATE POLICY c_read ON public.wash_complaints
  FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR is_wash_owner(wash_id));

-- ────────── wash_offers ──────────
CREATE POLICY o_manage ON public.wash_offers
  FOR ALL TO authenticated
  USING (is_wash_owner(wash_id))
  WITH CHECK (is_wash_owner(wash_id));

CREATE POLICY o_read ON public.wash_offers
  FOR SELECT TO anon, authenticated
  USING (true);

-- ────────── wash_services ──────────
CREATE POLICY s_manage ON public.wash_services
  FOR ALL TO authenticated
  USING (is_wash_owner(wash_id))
  WITH CHECK (is_wash_owner(wash_id));

CREATE POLICY s_read ON public.wash_services
  FOR SELECT TO anon, authenticated
  USING (true);

-- ────────── wash_staff ──────────
CREATE POLICY ws_owner ON public.wash_staff
  FOR ALL TO authenticated
  USING (is_wash_owner(wash_id))
  WITH CHECK (is_wash_owner(wash_id));

CREATE POLICY ws_self ON public.wash_staff
  FOR SELECT TO authenticated
  USING (staff_id = auth.uid());

-- ────────── wash_tickets ──────────
CREATE POLICY t_customer_insert ON public.wash_tickets
  FOR INSERT TO authenticated
  WITH CHECK (
    customer_id = auth.uid()
    AND status = 'booked'
    AND payment_status = 'unpaid'
    AND (created_by IS NULL OR created_by = auth.uid())
  );

CREATE POLICY t_customer_read ON public.wash_tickets
  FOR SELECT TO authenticated
  USING (customer_id = auth.uid());

CREATE POLICY t_delete_permission ON public.wash_tickets
  AS RESTRICTIVE FOR DELETE TO public
  USING (
    is_wash_owner(wash_id)
    OR (is_wash_staff(wash_id)
        AND COALESCE((SELECT (w.staff_perms ->> 'can_delete')::boolean
                      FROM washes w WHERE w.id = wash_tickets.wash_id), false))
  );

CREATE POLICY t_team ON public.wash_tickets
  FOR ALL TO authenticated
  USING (is_wash_owner(wash_id) OR is_wash_staff(wash_id))
  WITH CHECK (is_wash_owner(wash_id) OR is_wash_staff(wash_id));

CREATE POLICY wash_tickets_public_insert ON public.wash_tickets
  FOR INSERT TO authenticated
  WITH CHECK (
    status = ANY (ARRAY['booked','waiting'])
    AND (customer_id IS NULL OR customer_id = auth.uid())
    AND (created_by IS NULL OR created_by = auth.uid())
    AND payment_status = 'unpaid'
  );

-- ────────── washes ──────────
CREATE POLICY w_delete_admin_only ON public.washes
  AS RESTRICTIVE FOR DELETE TO public
  USING (is_admin());

CREATE POLICY w_manage ON public.washes
  FOR ALL TO authenticated
  USING (owner_id = auth.uid() OR is_admin())
  WITH CHECK (owner_id = auth.uid() OR is_admin());

CREATE POLICY w_read ON public.washes
  FOR SELECT TO anon, authenticated
  USING (COALESCE(is_active, true));
