-- Phase 3: restrict logo uploads while keeping logos publicly readable.

INSERT INTO storage.buckets (id, name, public)
VALUES ('wash-logos', 'wash-logos', true)
ON CONFLICT (id) DO UPDATE
SET public = true;

DROP POLICY IF EXISTS "Public read wash logos" ON storage.objects;
DROP POLICY IF EXISTS "Authenticated upload wash logos" ON storage.objects;
DROP POLICY IF EXISTS "Authenticated update wash logos" ON storage.objects;
DROP POLICY IF EXISTS "Authenticated delete wash logos" ON storage.objects;

CREATE POLICY "Public read wash logos"
ON storage.objects
FOR SELECT
TO public
USING (bucket_id = 'wash-logos');

CREATE POLICY "Wash owner/admin upload logos"
ON storage.objects
FOR INSERT
TO authenticated
WITH CHECK (
  bucket_id = 'wash-logos'
  AND public.is_wash_owner(split_part(name, '/', 1)::uuid)
);

CREATE POLICY "Wash owner/admin update logos"
ON storage.objects
FOR UPDATE
TO authenticated
USING (
  bucket_id = 'wash-logos'
  AND public.is_wash_owner(split_part(name, '/', 1)::uuid)
)
WITH CHECK (
  bucket_id = 'wash-logos'
  AND public.is_wash_owner(split_part(name, '/', 1)::uuid)
);

CREATE POLICY "Wash owner/admin delete logos"
ON storage.objects
FOR DELETE
TO authenticated
USING (
  bucket_id = 'wash-logos'
  AND public.is_wash_owner(split_part(name, '/', 1)::uuid)
);

