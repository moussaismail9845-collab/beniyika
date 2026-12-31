-- Run only against a disposable local PostgreSQL fixture, never production:
-- setup roles, a minimal version of the current schema, and synthetic records.
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.sub', true),'')::uuid $$;
GRANT USAGE ON SCHEMA auth TO authenticated, anon;
CREATE TABLE public.profiles (id uuid PRIMARY KEY, role text NOT NULL);
CREATE FUNCTION public.is_admin() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.profiles WHERE id = auth.uid() AND role = 'admin')
$$;
CREATE TABLE public.washes (
  id uuid PRIMARY KEY, name text NOT NULL, city text, phone text,
  logo_url text, is_open boolean, subscription_status text,
  subscription_plan text, trial_ends_at timestamptz, is_active boolean
);
GRANT SELECT, DELETE ON public.washes TO authenticated;
CREATE TABLE public.customer_favorites (wash_id uuid REFERENCES public.washes(id) ON DELETE CASCADE);
CREATE TABLE public.daily_closings (wash_id uuid REFERENCES public.washes(id) ON DELETE CASCADE);
CREATE TABLE public.expenses (wash_id uuid REFERENCES public.washes(id) ON DELETE CASCADE);
CREATE TABLE public.vehicles (wash_id uuid REFERENCES public.washes(id) ON DELETE CASCADE);
CREATE TABLE public.wash_complaints (wash_id uuid REFERENCES public.washes(id) ON DELETE CASCADE);
CREATE TABLE public.wash_offers (wash_id uuid REFERENCES public.washes(id) ON DELETE CASCADE);
CREATE TABLE public.wash_services (wash_id uuid REFERENCES public.washes(id) ON DELETE CASCADE);
CREATE TABLE public.wash_staff (wash_id uuid REFERENCES public.washes(id) ON DELETE CASCADE);
CREATE TABLE public.wash_tickets (wash_id uuid REFERENCES public.washes(id) ON DELETE CASCADE);
INSERT INTO public.profiles VALUES
  ('00000000-0000-0000-0000-000000000001','admin'),
  ('00000000-0000-0000-0000-000000000002','owner');
INSERT INTO public.washes (id,name,is_open,subscription_status,is_active) VALUES
  ('00000000-0000-0000-0000-000000000010','Empty test wash',true,'active',true),
  ('00000000-0000-0000-0000-000000000011','With history',true,'active',true);
-- Apply the proposed migration here in the isolated test database.
