-- Disposable PostgreSQL fixture only. NEVER run against an existing database.
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE SCHEMA auth;
CREATE SCHEMA beniyika_private;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
GRANT USAGE ON SCHEMA auth TO authenticated,anon;
CREATE TABLE public.profiles(id uuid PRIMARY KEY, role text);
CREATE FUNCTION public.is_admin() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$ SELECT EXISTS(SELECT 1 FROM public.profiles WHERE id=auth.uid() AND role='admin') $$;
CREATE FUNCTION public.is_wash_staff(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE TABLE public.washes(
 id uuid PRIMARY KEY, name text, owner_id uuid, address text, city text, phone text, logo_url text,
 latitude double precision, longitude double precision, is_open boolean, is_busy boolean,
 staff_perms jsonb, subscription_plan text, subscription_status text, trial_ends_at timestamptz,
 loyalty_offer text, loyalty_target integer, custom_debt_msg text, custom_ready_msg text,
 rating numeric, rating_count integer, is_active boolean
);
GRANT SELECT,INSERT,UPDATE ON public.washes TO authenticated;
INSERT INTO public.profiles VALUES
('00000000-0000-0000-0000-000000000001','admin'),
('00000000-0000-0000-0000-000000000002','owner'),
('00000000-0000-0000-0000-000000000003','owner');
INSERT INTO public.washes(id,name,owner_id,is_active,subscription_status,subscription_plan,trial_ends_at)
VALUES
('00000000-0000-0000-0000-000000000010','Synthetic trial','00000000-0000-0000-0000-000000000002',true,'trial','trial',now()+interval '2 days'),
('00000000-0000-0000-0000-000000000011','Synthetic legacy','00000000-0000-0000-0000-000000000002',true,'active','monthly',NULL),
('00000000-0000-0000-0000-000000000012','Synthetic archived','00000000-0000-0000-0000-000000000002',false,'active','monthly',NULL),
('00000000-0000-0000-0000-000000000013','Synthetic other','00000000-0000-0000-0000-000000000003',true,'trial','trial',now()+interval '1 day');
