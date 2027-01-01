-- Scope stays identical. Only row-independent predicates use an initplan.
SET LOCAL lock_timeout='4s';
ALTER POLICY f_own ON public.customer_favorites
  USING ((customer_id = (select auth.uid())))
  WITH CHECK ((customer_id = (select auth.uid())));
ALTER POLICY p_insert ON public.profiles
  WITH CHECK (((id = (select auth.uid())) AND (role = ANY (ARRAY['customer'::text, 'owner'::text]))));
ALTER POLICY p_read ON public.profiles
  USING (((id = (select auth.uid())) OR (select public.is_admin())));
ALTER POLICY p_update ON public.profiles
  USING ((id = (select auth.uid())))
  WITH CHECK (((id = (select auth.uid())) AND (role = (select public.my_role()))));
ALTER POLICY c_create ON public.wash_complaints
  WITH CHECK (((user_id = (select auth.uid())) AND (status = 'open'::text)));
ALTER POLICY c_read ON public.wash_complaints
  USING (((user_id = (select auth.uid())) OR public.is_wash_owner(wash_id)));
ALTER POLICY ws_self ON public.wash_staff
  USING ((staff_id = (select auth.uid())));
ALTER POLICY closed_ticket_visibility ON public.wash_tickets
  USING (((status <> 'delivered'::text) OR (customer_id = (select auth.uid())) OR beniyika_private.view_cash(wash_id) OR (select public.is_admin())));
ALTER POLICY t_customer_insert ON public.wash_tickets
  WITH CHECK (((customer_id = (select auth.uid())) AND (status = 'booked'::text) AND (payment_status = 'unpaid'::text) AND ((created_by IS NULL) OR (created_by = (select auth.uid())))));
ALTER POLICY t_customer_read ON public.wash_tickets
  USING ((customer_id = (select auth.uid())));
ALTER POLICY w_manage ON public.washes
  USING (((owner_id = (select auth.uid())) OR (select public.is_admin())))
  WITH CHECK (((owner_id = (select auth.uid())) OR (select public.is_admin())));

-- Match list ordering where it also covers the foreign key.
CREATE INDEX IF NOT EXISTS favorites_wash_fk ON public.customer_favorites(wash_id);
CREATE INDEX IF NOT EXISTS expenses_author_fk ON public.expenses(created_by);
CREATE INDEX IF NOT EXISTS expenses_wash_date ON public.expenses(wash_id,created_at DESC,id);
CREATE INDEX IF NOT EXISTS complaints_user_fk ON public.wash_complaints(user_id);
CREATE INDEX IF NOT EXISTS complaints_wash_date ON public.wash_complaints(wash_id,created_at DESC,id);
CREATE INDEX IF NOT EXISTS offers_wash_date ON public.wash_offers(wash_id,created_at DESC);
CREATE INDEX IF NOT EXISTS services_wash_name ON public.wash_services(wash_id,name);
CREATE INDEX IF NOT EXISTS staff_account_fk ON public.wash_staff(staff_id,wash_id);
CREATE INDEX IF NOT EXISTS tickets_author_fk ON public.wash_tickets(created_by);
CREATE INDEX IF NOT EXISTS tickets_customer_date ON public.wash_tickets(customer_id,created_at DESC,id);
CREATE INDEX IF NOT EXISTS tickets_vehicle_fk ON public.wash_tickets(vehicle_id);
CREATE INDEX IF NOT EXISTS washes_owner_fk ON public.washes(owner_id);

-- The three public endpoints already use qualified relations and check tracking
-- tokens. Keep the grants and token checks, remove the mutable name resolution.
ALTER FUNCTION public.get_ticket_by_track_token(text) SET search_path='';
ALTER FUNCTION public.submit_ticket_inquiry(uuid,text,text) SET search_path='';
ALTER FUNCTION public.submit_ticket_review(uuid,integer,text,text) SET search_path='';
