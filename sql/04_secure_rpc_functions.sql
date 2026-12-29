-- ============================================================
-- 04_secure_rpc_functions.sql
-- مزامنة مع الإنتاج — 2026-12-29
-- 11 دالة RPC على schema public
-- ============================================================

-- ────────── is_admin ──────────
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'admin');
$function$;

-- ────────── is_wash_owner ──────────
CREATE OR REPLACE FUNCTION public.is_wash_owner(p_wash_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  select public.is_admin() or exists (
    select 1 from public.washes where id = p_wash_id and owner_id = auth.uid());
$function$;

-- ────────── is_wash_staff ──────────
CREATE OR REPLACE FUNCTION public.is_wash_staff(p_wash_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  select exists (
    select 1 from public.wash_staff where wash_id = p_wash_id and staff_id = auth.uid());
$function$;

-- ────────── my_role ──────────
CREATE OR REPLACE FUNCTION public.my_role()
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  select role from public.profiles where id = auth.uid();
$function$;

-- ────────── get_ticket_by_track_token ──────────
CREATE OR REPLACE FUNCTION public.get_ticket_by_track_token(p_track_token text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  select jsonb_build_object(
    'id', id, 'wash_id', wash_id, 'track_token', track_token,
    'plate_number', plate_number, 'car_info', car_info,
    'service_name', service_name, 'status', status, 'rating', rating,
    'created_at', created_at, 'started_at', started_at, 'ready_at', ready_at)
  from public.wash_tickets
  where track_token::text = p_track_token;
$function$;

-- ────────── submit_ticket_inquiry ──────────
CREATE OR REPLACE FUNCTION public.submit_ticket_inquiry(
  p_ticket_id uuid, p_message text, p_track_token text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public'
AS $function$
begin
  if coalesce(btrim(p_message), '') = '' then
    raise exception 'message required';
  end if;
  update public.wash_tickets
    set customer_inquiry = left(btrim(p_message), 500), inquiry_unread = true
    where id = p_ticket_id and track_token::text = p_track_token;
  if not found then raise exception 'ticket not found'; end if;
end
$function$;

-- ────────── submit_ticket_review ──────────
CREATE OR REPLACE FUNCTION public.submit_ticket_review(
  p_ticket_id uuid, p_rating integer, p_note text, p_track_token text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public'
AS $function$
declare v_wash uuid;
begin
  if p_rating is null or p_rating not between 1 and 5 then
    raise exception 'bad rating';
  end if;
  update public.wash_tickets
    set rating = p_rating,
        review_note = left(nullif(btrim(p_note), ''), 500),
        review_unread = true
    where id = p_ticket_id and track_token::text = p_track_token
      and status = 'delivered' and rating is null
    returning wash_id into v_wash;
  if v_wash is null then raise exception 'not allowed'; end if;
  update public.washes set (rating, rating_count) = (
    select round(avg(rating)::numeric, 2), count(*)
    from public.wash_tickets where wash_id = v_wash and rating is not null)
  where id = v_wash;
end
$function$;

-- ────────── get_wash_pins ──────────
CREATE OR REPLACE FUNCTION public.get_wash_pins(p_wash_id uuid)
RETURNS TABLE(owner_pin text, staff_pin text) LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Unauthorized'; END IF;
  RETURN QUERY
    SELECT w.owner_pin, w.staff_pin FROM public.washes w
    WHERE w.id = p_wash_id AND w.owner_id = auth.uid();
END;
$function$;

-- ────────── update_wash_pins ──────────
CREATE OR REPLACE FUNCTION public.update_wash_pins(
  p_wash_id uuid, p_owner_pin text, p_staff_pin text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Unauthorized'; END IF;
  UPDATE public.washes
    SET owner_pin = NULLIF(btrim(p_owner_pin), ''),
        staff_pin = NULLIF(btrim(p_staff_pin), '')
    WHERE id = p_wash_id AND owner_id = auth.uid();
  IF NOT FOUND THEN RAISE EXCEPTION 'Wash not found or access denied'; END IF;
END;
$function$;

-- ────────── advance_ticket_status ──────────
CREATE OR REPLACE FUNCTION public.advance_ticket_status(
  p_ticket_id uuid, p_new_status text, p_payment_method text DEFAULT 'cash')
RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public'
AS $function$
declare t wash_tickets;
begin
  select * into t from wash_tickets where id = p_ticket_id for update;
  if not found or not (
    exists (select 1 from washes w where w.id = t.wash_id and w.owner_id = auth.uid())
    or exists (select 1 from wash_staff s where s.wash_id = t.wash_id and s.staff_id = auth.uid())
  ) then raise exception 'not allowed'; end if;
  if t.status in ('delivered','cancelled') then raise exception 'ticket closed'; end if;
  perform advance_ticket_status_internal(p_ticket_id, p_new_status, p_payment_method);
end
$function$;

-- ────────── advance_ticket_status_internal ──────────
CREATE OR REPLACE FUNCTION public.advance_ticket_status_internal(
  p_ticket_id uuid, p_new_status text, p_payment_method text DEFAULT 'cash')
RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE v_ticket RECORD;
BEGIN
  SELECT * INTO v_ticket FROM public.wash_tickets WHERE id = p_ticket_id;
  IF NOT FOUND THEN RETURN; END IF;

  IF p_new_status = 'waiting' THEN
    UPDATE public.wash_tickets
      SET status = 'waiting', is_appointment = FALSE, created_at = NOW()
      WHERE id = p_ticket_id;

  ELSIF p_new_status = 'washing' THEN
    UPDATE public.wash_tickets
      SET status = 'washing', started_at = NOW()
      WHERE id = p_ticket_id;

  ELSIF p_new_status = 'ready' THEN
    UPDATE public.wash_tickets
      SET status = 'ready', ready_at = NOW()
      WHERE id = p_ticket_id;

  ELSIF p_new_status = 'cancelled' THEN
    UPDATE public.wash_tickets SET status = 'cancelled'
      WHERE id = p_ticket_id;

  ELSIF p_new_status = 'delivered' THEN
    UPDATE public.wash_tickets
      SET status = 'delivered',
          completed_at = NOW(),
          payment_method = p_payment_method,
          payment_status = CASE
            WHEN p_payment_method = 'debt' THEN 'unpaid'
            WHEN p_payment_method = 'free_loyalty' THEN 'free_loyalty'
            ELSE 'paid'
          END
      WHERE id = p_ticket_id;

    INSERT INTO public.vehicles
      (wash_id, plate_number, car_brand, customer_name, customer_phone, loyalty_points, total_debt)
    VALUES (
      v_ticket.wash_id,
      UPPER(TRIM(v_ticket.plate_number)),
      v_ticket.car_info,
      v_ticket.customer_name,
      v_ticket.customer_phone,
      CASE WHEN p_payment_method = 'free_loyalty' THEN 0 ELSE 1 END,
      CASE WHEN p_payment_method = 'debt' THEN v_ticket.price ELSE 0 END
    )
    ON CONFLICT (wash_id, plate_number) DO UPDATE SET
      loyalty_points = CASE
        WHEN p_payment_method = 'free_loyalty' THEN 0
        ELSE public.vehicles.loyalty_points + 1
      END,
      total_debt = CASE
        WHEN p_payment_method = 'debt' THEN public.vehicles.total_debt + v_ticket.price
        ELSE public.vehicles.total_debt
      END,
      customer_name = COALESCE(NULLIF(EXCLUDED.customer_name, ''), public.vehicles.customer_name),
      customer_phone = COALESCE(NULLIF(EXCLUDED.customer_phone, ''), public.vehicles.customer_phone),
      updated_at = NOW();
  END IF;
END;
$function$;
