-- Execute after fixture and proposed migration on the disposable local DB.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
DO $$
BEGIN
  BEGIN
    PERFORM public.admin_manage_wash('00000000-0000-0000-0000-000000000010','Empty test wash','delete');
    RAISE EXCEPTION 'Nonadmin delete unexpectedly allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  IF EXISTS (SELECT 1 FROM public.get_admin_washes_with_activity()) THEN
    RAISE EXCEPTION 'Admin list exposed to nonadmin';
  END IF;
END $$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
DO $$
BEGIN
  BEGIN
    DELETE FROM public.washes WHERE id='00000000-0000-0000-0000-000000000010';
    RAISE EXCEPTION 'Direct admin delete bypass';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  IF public.admin_manage_wash('00000000-0000-0000-0000-000000000010','Stale name','delete') <> 'changed' THEN
    RAISE EXCEPTION 'Name check failed';
  END IF;
END $$;
RESET ROLE;
DO $$
DECLARE
  table_name text;
  w uuid := '00000000-0000-0000-0000-000000000011';
BEGIN
  FOREACH table_name IN ARRAY ARRAY['customer_favorites','daily_closings','expenses',
    'vehicles','wash_complaints','wash_offers','wash_services','wash_staff','wash_tickets']
  LOOP
    EXECUTE format('INSERT INTO public.%I VALUES ($1)',table_name) USING w;
    IF public.admin_manage_wash(w,'With history','delete') <> 'related_records' THEN
      RAISE EXCEPTION 'Related % should block deletion', table_name;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.washes WHERE id=w) THEN
      RAISE EXCEPTION 'Wash deleted with history';
    END IF;
    EXECUTE format('DELETE FROM public.%I WHERE wash_id=$1',table_name) USING w;
  END LOOP;
  INSERT INTO public.wash_tickets VALUES (w);
  IF public.admin_manage_wash(w,'With history','archive') <> 'archived' THEN
    RAISE EXCEPTION 'Archive RPC failed';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.wash_tickets WHERE wash_id=w)
      OR EXISTS (SELECT 1 FROM public.washes WHERE id=w AND (is_active OR is_open)) THEN
    RAISE EXCEPTION 'Archive failed to preserve history or disable wash';
  END IF;
  IF public.admin_manage_wash(w,'With history','restore') <> 'restored' THEN
    RAISE EXCEPTION 'Restore RPC failed';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.washes WHERE id=w AND is_active AND NOT is_open) THEN
    RAISE EXCEPTION 'Restore failed';
  END IF;
  IF public.admin_manage_wash('00000000-0000-0000-0000-000000000010','Empty test wash','delete') <> 'deleted' THEN
    RAISE EXCEPTION 'Empty test wash not deleted';
  END IF;
  IF EXISTS (SELECT 1 FROM public.washes WHERE id='00000000-0000-0000-0000-000000000010') THEN
    RAISE EXCEPTION 'Deleted wash still exists';
  END IF;
END $$;
-- A future FK is automatically checked; an unguarded wash_id table blocks
-- deletion conservatively instead of risking a cascade or orphaned record.
INSERT INTO public.washes (id,name,is_active) VALUES
  ('00000000-0000-0000-0000-000000000012','Future schema',true);
CREATE TABLE public.future_records (wash_id uuid REFERENCES public.washes(id) ON DELETE CASCADE);
INSERT INTO public.future_records VALUES ('00000000-0000-0000-0000-000000000012');
DO $$
BEGIN
  IF public.admin_manage_wash('00000000-0000-0000-0000-000000000012','Future schema','delete') <> 'related_records' THEN
    RAISE EXCEPTION 'Future FK not protected';
  END IF;
END $$;
DROP TABLE public.future_records;
CREATE TABLE public.future_unlinked_records (wash_id uuid);
DO $$
BEGIN
  IF public.admin_manage_wash('00000000-0000-0000-0000-000000000012','Future schema','delete') <> 'related_records' THEN
    RAISE EXCEPTION 'Unknown schema did not fail closed';
  END IF;
END $$;
DROP TABLE public.future_unlinked_records;
SET ROLE anon;
DO $$
BEGIN
  BEGIN
    PERFORM public.admin_manage_wash('00000000-0000-0000-0000-000000000012','Future schema','delete');
    RAISE EXCEPTION 'Anonymous delete unexpectedly allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
RESET ROLE;
