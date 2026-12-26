-- Phase 1: enable RLS and enforce active-plate uniqueness.

ALTER TABLE public.washes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wash_tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wash_services ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.expenses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.daily_closings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wash_offers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wash_complaints ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wash_staff ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customer_favorites ENABLE ROW LEVEL SECURITY;

CREATE UNIQUE INDEX IF NOT EXISTS wash_tickets_active_plate_per_wash
ON public.wash_tickets (wash_id, plate_number)
WHERE status IN ('booked', 'waiting', 'washing', 'ready');

