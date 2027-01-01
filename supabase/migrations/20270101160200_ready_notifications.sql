-- Opt-in per visit. Provision channels only after official WhatsApp approval.
SET LOCAL lock_timeout='4s';
CREATE TABLE beniyika_private.ready_channels(
 wash_id uuid PRIMARY KEY REFERENCES public.washes(id),
 enabled boolean NOT NULL DEFAULT false
);
CREATE TABLE beniyika_private.ready_notifications(
 ticket_id uuid PRIMARY KEY,
 wash_id uuid NOT NULL,
 owner_id uuid NOT NULL,
 phone text NOT NULL,
 consent_at timestamptz NOT NULL,
 state text NOT NULL CHECK(state IN ('consented','revoked','manual','queued','sending','accepted','unknown','failed')),
 queued_at timestamptz, claimed_at timestamptz,provider_id text
);
CREATE INDEX ready_jobs ON beniyika_private.ready_notifications(wash_id,queued_at) WHERE state='queued';
ALTER TABLE beniyika_private.ready_channels ENABLE ROW LEVEL SECURITY;
ALTER TABLE beniyika_private.ready_notifications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON beniyika_private.ready_channels,beniyika_private.ready_notifications FROM PUBLIC,anon,authenticated;

CREATE FUNCTION public.ready_consent(p_ticket uuid,p_phone text,p_allow boolean DEFAULT NULL)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE t public.wash_tickets; number text;
BEGIN
 SELECT x.* INTO t FROM public.wash_tickets x JOIN public.washes w ON x.wash_id=w.id
 JOIN beniyika_private.ready_channels c ON c.wash_id=w.id
 WHERE x.id=p_ticket AND w.owner_id=auth.uid() AND c.enabled AND w.is_active IS TRUE
 AND x.status IN ('waiting','washing') AND x.customer_phone=p_phone FOR UPDATE OF x;
 IF NOT FOUND THEN RETURN 'disabled'; END IF;
 number:=regexp_replace(t.customer_phone,'[^0-9]','','g');
 IF number ~ '^05[0-9]{9}$' THEN number:='9'||number; END IF;
 IF number ~ '^5[0-9]{9}$' THEN number:='90'||number; END IF;
 IF number !~ '^905[0-9]{9}$' THEN RETURN 'disabled'; END IF;
 IF p_allow IS TRUE THEN
  INSERT INTO beniyika_private.ready_notifications(ticket_id,wash_id,owner_id,phone,consent_at,state)
  VALUES(t.id,t.wash_id,auth.uid(),t.customer_phone,clock_timestamp(),'consented')
  ON CONFLICT(ticket_id) DO UPDATE SET phone=excluded.phone,owner_id=excluded.owner_id,
     state='consented',consent_at=excluded.consent_at
     WHERE ready_notifications.state IN ('revoked','consented');
 ELSIF p_allow IS FALSE THEN
  UPDATE beniyika_private.ready_notifications SET state='revoked',phone=''
  WHERE ticket_id=t.id AND state='consented';
 END IF;
 RETURN CASE WHEN EXISTS(SELECT FROM beniyika_private.ready_notifications WHERE ticket_id=t.id
   AND state='consented' AND phone=t.customer_phone AND owner_id=auth.uid()) THEN 'on' ELSE 'off' END;
END $$;

-- One reservation per ticket. Commit the choice and transition together.
CREATE FUNCTION public.manual_ready(p_ticket uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE t public.wash_tickets;
BEGIN
 SELECT x.* INTO t FROM public.wash_tickets x WHERE x.id=p_ticket AND x.status='washing'
 AND (public.is_wash_owner(x.wash_id) OR public.is_wash_staff(x.wash_id)) FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Visit changed' USING ERRCODE='42501'; END IF;
 UPDATE beniyika_private.ready_notifications SET state='manual',phone=''
 WHERE ticket_id=t.id AND state='consented';
 IF EXISTS(SELECT FROM beniyika_private.ready_notifications WHERE ticket_id=t.id AND
 state IN ('queued','sending','accepted','unknown','failed')) THEN RAISE EXCEPTION 'Notification reserved'; END IF;
 PERFORM public.advance_ticket_status(t.id,'ready',NULL);
END $$;

CREATE FUNCTION beniyika_private.on_ready() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NEW.status='ready' AND OLD.status='washing' AND NEW.ready_at IS NOT NULL AND
   (public.is_wash_owner(NEW.wash_id) OR public.is_wash_staff(NEW.wash_id)) THEN
   UPDATE beniyika_private.ready_notifications SET state='queued', queued_at=clock_timestamp()
   WHERE ticket_id=NEW.id AND state='consented' AND phone=NEW.customer_phone AND wash_id=NEW.wash_id;
 END IF;
 IF NEW.status IN ('delivered','cancelled') OR OLD.customer_phone IS DISTINCT FROM NEW.customer_phone THEN
   UPDATE beniyika_private.ready_notifications SET state='revoked',phone=''
   WHERE ticket_id=NEW.id AND state IN ('queued','consented');
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER on_ready_notification AFTER UPDATE OF status,customer_phone ON public.wash_tickets
 FOR EACH ROW EXECUTE FUNCTION beniyika_private.on_ready();

-- Only the trusted dispatcher can claim work. Never automatically reclaim a
-- timed-out API call, because Meta might already have accepted its message.
CREATE FUNCTION public.claim_ready_message(p_wash uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE job beniyika_private.ready_notifications; dest text;
BEGIN
 SELECT n.* INTO job FROM beniyika_private.ready_notifications n
 JOIN public.wash_tickets t ON t.id=n.ticket_id AND t.wash_id=n.wash_id
 JOIN public.washes w ON w.id=n.wash_id AND w.owner_id=n.owner_id
 JOIN beniyika_private.ready_channels c ON c.wash_id=w.id
 WHERE n.wash_id=p_wash AND n.state='queued' AND c.enabled AND w.is_active
 AND t.status='ready' AND t.customer_phone=n.phone AND n.queued_at>now()-interval '15 minutes'
 AND ((w.subscription_status='trial' AND w.trial_ends_at>now()) OR
 (w.subscription_status='active' AND (w.paid_subscription_ends_at IS NULL OR w.paid_subscription_ends_at>now())))
 ORDER BY n.queued_at LIMIT 1 FOR UPDATE OF n SKIP LOCKED;
 IF NOT FOUND THEN RETURN NULL; END IF;
 dest:=regexp_replace(job.phone,'[^0-9]','','g');
 UPDATE beniyika_private.ready_notifications SET state='sending',claimed_at=clock_timestamp(),phone=''
 WHERE ticket_id=job.ticket_id;
 RETURN jsonb_build_object('id',job.ticket_id,'to','90'||right(dest,10));
END $$;

CREATE FUNCTION public.finish_ready_message(p_ticket uuid,p_result text,p_provider text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF p_result NOT IN ('accepted','unknown','failed') THEN RAISE EXCEPTION 'Invalid outcome'; END IF;
 UPDATE beniyika_private.ready_notifications SET state=p_result,provider_id=p_provider
 WHERE ticket_id=p_ticket AND state='sending';
END $$;
REVOKE ALL ON FUNCTION public.ready_consent(uuid,text,boolean),public.manual_ready(uuid),
 beniyika_private.on_ready(),public.claim_ready_message(uuid),public.finish_ready_message(uuid,text,text)
 FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.ready_consent(uuid,text,boolean),public.manual_ready(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.claim_ready_message(uuid),public.finish_ready_message(uuid,text,text) TO service_role;
