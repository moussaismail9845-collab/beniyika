-- ============================================================
-- 01_rls_constraints.sql
-- مزامنة مع الإنتاج — 2026-12-29
-- الفهارس الفريدة الفعلية على قاعدة البيانات
-- ============================================================

-- daily_closings: إقفال يومي واحد لكل مغسلة/يوم
CREATE UNIQUE INDEX IF NOT EXISTS daily_closings_one_per_wash_day
  ON public.daily_closings (wash_id, closing_day)
  WHERE closing_day IS NOT NULL;

-- vehicles: سيارة واحدة لكل لوحة في المغسلة
CREATE UNIQUE INDEX IF NOT EXISTS vehicles_wash_id_plate_number_key
  ON public.vehicles (wash_id, plate_number);

-- wash_tickets: لوحة نشطة واحدة لكل مغسلة (waiting/washing/ready فقط — لا booked)
CREATE UNIQUE INDEX IF NOT EXISTS unique_active_vehicle_per_wash
  ON public.wash_tickets (wash_id, upper(TRIM(plate_number)))
  WHERE status IN ('waiting','washing','ready');

-- wash_tickets: منع إرسال الحجز مرتين (idempotency)
CREATE UNIQUE INDEX IF NOT EXISTS wash_tickets_client_request_id_key
  ON public.wash_tickets (client_request_id);

-- wash_tickets: track_token فريد
CREATE UNIQUE INDEX IF NOT EXISTS wash_tickets_track_token_key
  ON public.wash_tickets (track_token);
