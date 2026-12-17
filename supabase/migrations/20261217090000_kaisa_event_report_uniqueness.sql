-- Preserve legacy reports and their moderation history. Seed one claim per
-- existing reporter/event pair, including pairs with historical duplicates.
BEGIN;

LOCK TABLE public.kaisa_event_private_reports IN SHARE ROW EXCLUSIVE MODE;

CREATE TABLE kaisa_monitoring_private.event_report_claims (
  reporter_id uuid NOT NULL,
  event_id uuid NOT NULL,
  PRIMARY KEY (reporter_id, event_id)
);

ALTER TABLE kaisa_monitoring_private.event_report_claims ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON kaisa_monitoring_private.event_report_claims FROM PUBLIC, anon, authenticated;

INSERT INTO kaisa_monitoring_private.event_report_claims (reporter_id, event_id)
SELECT DISTINCT reporter_id, event_id
FROM public.kaisa_event_private_reports;

ALTER POLICY event_private_report_submit ON public.kaisa_event_private_reports
WITH CHECK (
  reporter_id = (SELECT auth.uid())
  AND (SELECT public.kaisa_is_tier2(auth.uid()))
  AND EXISTS (
    SELECT 1 FROM public.kaisa_events e
    WHERE e.id = kaisa_event_private_reports.event_id AND e.status = 'published'
  )
);

CREATE FUNCTION kaisa_monitoring_private.claim_event_report()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  INSERT INTO kaisa_monitoring_private.event_report_claims (reporter_id, event_id)
  VALUES (NEW.reporter_id, NEW.event_id)
  ON CONFLICT (reporter_id, event_id) DO NOTHING;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Event already reported' USING ERRCODE = 'KAR01';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION kaisa_monitoring_private.claim_event_report()
FROM PUBLIC, anon, authenticated;

-- AFTER INSERT checks the existing insert policy and report validation first.
-- The claim and report commit or roll back together.
CREATE TRIGGER claim_event_report
AFTER INSERT ON public.kaisa_event_private_reports
FOR EACH ROW EXECUTE FUNCTION kaisa_monitoring_private.claim_event_report();

CREATE FUNCTION kaisa_monitoring_private.event_private_report_status(p_event_id uuid)
RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT CASE
    WHEN auth.uid() IS NULL THEN 'ineligible'
    WHEN EXISTS (
      SELECT 1 FROM kaisa_monitoring_private.event_report_claims c
      WHERE c.reporter_id = auth.uid() AND c.event_id = p_event_id
    ) THEN 'reported'
    WHEN public.kaisa_is_tier2(auth.uid()) THEN 'eligible'
    ELSE 'ineligible'
  END;
$$;
REVOKE ALL ON FUNCTION kaisa_monitoring_private.event_private_report_status(uuid)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION kaisa_monitoring_private.event_private_report_status(uuid)
TO authenticated;

CREATE FUNCTION public.kaisa_event_private_report_status(p_event_id uuid)
RETURNS text
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = ''
AS $$
  SELECT kaisa_monitoring_private.event_private_report_status(p_event_id);
$$;
REVOKE ALL ON FUNCTION public.kaisa_event_private_report_status(uuid)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.kaisa_event_private_report_status(uuid)
TO authenticated;

-- Keep every case and action accessible through the existing authorization.
-- The oldest report per pair is counted. The report ID breaks timestamp ties.
CREATE OR REPLACE FUNCTION kaisa_monitoring_private.event_moderation_queue()
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  PERFORM kaisa_monitoring_private.require_operations_moderation();

  RETURN (
    SELECT COALESCE(
      jsonb_agg(to_jsonb(q) ORDER BY q.reported_at DESC, q.report_id),
      '[]'::jsonb
    )
    FROM (
      SELECT
        r.id AS report_id,
        r.event_id,
        r.category AS report_category,
        r.explanation,
        r.created_at AS reported_at,
        row_number() OVER (
          PARTITION BY r.reporter_id, r.event_id ORDER BY r.created_at, r.id
        ) > 1 AS historical_duplicate,
        e.title AS event_title,
        e.organization_name,
        e.category AS event_category,
        e.description AS event_description,
        e.location,
        e.starts_at,
        e.ends_at,
        e.status AS event_status,
        COALESCE(c.status, 'pending') AS moderation_status,
        c.reviewed_at,
        c.latest_reason,
        c.updated_at,
        (
          SELECT COUNT(*)
          FROM kaisa_monitoring_private.event_moderation_history h
          WHERE h.report_id = r.id
        ) AS action_count
      FROM public.kaisa_event_private_reports r
      LEFT JOIN public.kaisa_events e ON e.id = r.event_id
      LEFT JOIN kaisa_monitoring_private.event_moderation_cases c ON c.report_id = r.id
    ) q
  );
END;
$$;

NOTIFY pgrst, 'reload schema';
COMMIT;
