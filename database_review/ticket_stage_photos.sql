-- Review and apply manually after confirming the wash and ticket IDs are UUIDs.
-- This migration is intentionally not executed by the application or CI.
-- Staff accounts must be assigned trusted app_metadata claims:
-- role = "staff", wash_id = the UUID of their wash.
-- Keep metadata after a ticket or wash is deleted so scheduled cleanup can
-- still remove its private storage object after the retention period.

CREATE EXTENSION IF NOT EXISTS pg_cron;
CREATE EXTENSION IF NOT EXISTS pg_net WITH SCHEMA extensions;

CREATE TABLE IF NOT EXISTS public.wash_ticket_photos (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  wash_id uuid REFERENCES public.washes(id) ON DELETE SET NULL,
  ticket_id uuid REFERENCES public.wash_tickets(id) ON DELETE SET NULL,
  stage text NOT NULL CHECK (stage IN ('pickup', 'before', 'after')),
  slot smallint NOT NULL CHECK (slot BETWEEN 1 AND 4),
  storage_path text NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (ticket_id, stage, slot),
  CHECK (
    storage_path ~ (
      '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/'
      || '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/'
      || stage || '/[^/]+$'
    )
  )
);

ALTER TABLE public.wash_ticket_photos ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.can_manage_ticket_photos(
  target_ticket_id uuid,
  target_wash_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.wash_tickets AS ticket
    JOIN public.washes AS wash ON wash.id = ticket.wash_id
    WHERE ticket.id = target_ticket_id
      AND ticket.wash_id = target_wash_id
      AND (
        wash.owner_id = (SELECT auth.uid())
        OR (SELECT auth.jwt() -> 'app_metadata' ->> 'role') = 'admin'
        OR (
          (SELECT auth.jwt() -> 'app_metadata' ->> 'role') = 'staff'
          AND (SELECT auth.jwt() -> 'app_metadata' ->> 'wash_id')
            = wash.id::text
        )
      )
  );
$$;

CREATE OR REPLACE FUNCTION public.can_access_ticket_photo_path(target_path text)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  path_parts text[];
BEGIN
  path_parts := storage.foldername(target_path);
  IF COALESCE(array_length(path_parts, 1), 0) <> 3
    OR path_parts[3] NOT IN ('pickup', 'before', 'after')
    OR path_parts[1] !~
      '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
    OR path_parts[2] !~
      '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
  THEN
    RETURN false;
  END IF;

  RETURN public.can_manage_ticket_photos(
    path_parts[2]::uuid,
    path_parts[1]::uuid
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.can_manage_ticket_photos(uuid, uuid)
  TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_access_ticket_photo_path(text)
  TO authenticated;

DROP POLICY IF EXISTS wash_ticket_photos_select
  ON public.wash_ticket_photos;
CREATE POLICY wash_ticket_photos_select
  ON public.wash_ticket_photos
  FOR SELECT TO authenticated
  USING (
    created_at >= now() - interval '30 days'
    AND public.can_manage_ticket_photos(ticket_id, wash_id)
  );

DROP POLICY IF EXISTS wash_ticket_photos_insert
  ON public.wash_ticket_photos;
CREATE POLICY wash_ticket_photos_insert
  ON public.wash_ticket_photos
  FOR INSERT TO authenticated
  WITH CHECK (public.can_manage_ticket_photos(ticket_id, wash_id));

DROP POLICY IF EXISTS wash_ticket_photos_delete
  ON public.wash_ticket_photos;
CREATE POLICY wash_ticket_photos_delete
  ON public.wash_ticket_photos
  FOR DELETE TO authenticated
  USING (public.can_manage_ticket_photos(ticket_id, wash_id));

GRANT SELECT, INSERT, DELETE ON public.wash_ticket_photos TO authenticated;

INSERT INTO storage.buckets (
  id,
  name,
  public,
  file_size_limit,
  allowed_mime_types
)
VALUES (
  'wash-ticket-photos',
  'wash-ticket-photos',
  false,
  10485760,
  ARRAY['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif']
)
ON CONFLICT (id) DO UPDATE SET
  public = EXCLUDED.public,
  file_size_limit = EXCLUDED.file_size_limit,
  allowed_mime_types = EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS wash_ticket_photos_storage_select
  ON storage.objects;
CREATE POLICY wash_ticket_photos_storage_select
  ON storage.objects
  FOR SELECT TO authenticated
  USING (
    bucket_id = 'wash-ticket-photos'
    AND public.can_access_ticket_photo_path(name)
    AND EXISTS (
      SELECT 1
      FROM public.wash_ticket_photos AS photo
      WHERE photo.storage_path = name
        AND photo.created_at >= now() - interval '30 days'
        AND public.can_manage_ticket_photos(photo.ticket_id, photo.wash_id)
    )
  );

DROP POLICY IF EXISTS wash_ticket_photos_storage_insert
  ON storage.objects;
CREATE POLICY wash_ticket_photos_storage_insert
  ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'wash-ticket-photos'
    AND public.can_access_ticket_photo_path(name)
  );

DROP POLICY IF EXISTS wash_ticket_photos_storage_delete
  ON storage.objects;
CREATE POLICY wash_ticket_photos_storage_delete
  ON storage.objects
  FOR DELETE TO authenticated
  USING (
    bucket_id = 'wash-ticket-photos'
    AND public.can_access_ticket_photo_path(name)
  );

-- Before scheduling, deploy cleanup-ticket-photos and set the same random
-- value as TICKET_PHOTO_CLEANUP_TOKEN with `supabase secrets set`.
-- Replace both placeholders, then create the two Vault secrets once.
SELECT vault.create_secret(
  'https://<project-ref>.supabase.co/functions/v1/cleanup-ticket-photos',
  'ticket_photo_cleanup_url'
);
SELECT vault.create_secret(
  '<same-random-token-configured-for-the-edge-function>',
  'ticket_photo_cleanup_token'
);

SELECT cron.unschedule(jobid)
FROM cron.job
WHERE jobname = 'cleanup-ticket-stage-photos';

SELECT cron.schedule(
  'cleanup-ticket-stage-photos',
  '17 * * * *',
  $job$
    SELECT net.http_post(
      url := (
        SELECT decrypted_secret
        FROM vault.decrypted_secrets
        WHERE name = 'ticket_photo_cleanup_url'
      ),
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-cleanup-token', (
          SELECT decrypted_secret
          FROM vault.decrypted_secrets
          WHERE name = 'ticket_photo_cleanup_token'
        )
      ),
      body := '{}'::jsonb
    );
  $job$
);
