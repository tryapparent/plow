CREATE TABLE plow_load.spend (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    window_start_ms bigint NOT NULL CHECK (window_start_ms >= 0),
    cutoff_ms bigint NOT NULL CHECK (cutoff_ms > window_start_ms AND cutoff_ms - window_start_ms <= 604800000),
    pricing_revision text NOT NULL CHECK (pricing_revision <> ''),
    attribution_revision text NOT NULL CHECK (attribution_revision <> ''),
    partial boolean NOT NULL,
    unresolved_receipts bigint NOT NULL CHECK (unresolved_receipts >= 0),
    summary jsonb NOT NULL,
    samples jsonb NOT NULL,
    published_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE VIEW plow_read.spend_latest AS
SELECT window_start_ms, cutoff_ms, pricing_revision, attribution_revision, partial,
       unresolved_receipts, summary->'totals' AS totals, published_at
FROM plow_load.spend;

CREATE VIEW plow_read.spend_by_activity AS
SELECT snapshot.cutoff_ms, category.activity, category.totals
FROM plow_load.spend snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.summary->'categories') AS category(activity text, totals jsonb);

CREATE VIEW plow_read.spend_by_day AS
SELECT snapshot.cutoff_ms, day."dayMs" AS day_ms, day."pointMs" AS point_ms, day.daily, day.cumulative
FROM plow_load.spend snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.summary->'days') AS day(
    "dayMs" bigint, "pointMs" bigint, daily jsonb, cumulative jsonb
);

CREATE VIEW plow_read.spend_receipts AS
SELECT snapshot.cutoff_ms, receipt."sessionId" AS session_id, receipt."timestampMs" AS timestamp_ms,
       receipt."eventId" AS event_id, receipt.status, receipt."estimatedUsdNano" AS estimated_usd_nano,
       receipt."usageGap" AS usage_gap, receipt.activity, receipt."activityStatus" AS activity_status,
       receipt.reference, receipt."activityReference" AS activity_reference
FROM plow_load.spend snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.samples) AS receipt(
    "sessionId" text, "timestampMs" bigint, "eventId" text, status text, "estimatedUsdNano" bigint,
    "usageGap" boolean, activity text, "activityStatus" text, reference jsonb, "activityReference" jsonb
);

CREATE FUNCTION plow_load.publish_spend(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    stored plow_load.spend;
    candidate plow_load.spend;
BEGIN
    candidate.window_start_ms := (batch->>'windowStartMs')::bigint;
    candidate.cutoff_ms := (batch->>'cutoffMs')::bigint;
    candidate.pricing_revision := batch->>'pricingRevision';
    candidate.attribution_revision := batch->>'attributionRevision';
    candidate.partial := (batch->>'partial')::boolean;
    candidate.unresolved_receipts := (batch->>'unresolvedReceipts')::bigint;
    candidate.summary := batch->'summary';
    candidate.samples := batch->'samples';

    IF jsonb_typeof(candidate.summary->'totals') IS DISTINCT FROM 'object'
       OR jsonb_typeof(candidate.summary->'categories') IS DISTINCT FROM 'array'
       OR jsonb_typeof(candidate.summary->'days') IS DISTINCT FROM 'array'
       OR jsonb_typeof(candidate.samples) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid spend publication';
    END IF;

    INSERT INTO plow_load.spend AS publication (
        window_start_ms, cutoff_ms, pricing_revision, attribution_revision, partial, unresolved_receipts, summary, samples
    ) VALUES (
        candidate.window_start_ms, candidate.cutoff_ms, candidate.pricing_revision, candidate.attribution_revision,
        candidate.partial, candidate.unresolved_receipts, candidate.summary, candidate.samples
    )
    ON CONFLICT (singleton) DO UPDATE SET
        window_start_ms = excluded.window_start_ms, cutoff_ms = excluded.cutoff_ms,
        pricing_revision = excluded.pricing_revision, attribution_revision = excluded.attribution_revision,
        partial = excluded.partial, unresolved_receipts = excluded.unresolved_receipts,
        summary = excluded.summary, samples = excluded.samples, published_at = excluded.published_at
    WHERE publication.cutoff_ms < excluded.cutoff_ms;

    SELECT * INTO STRICT stored FROM plow_load.spend;
    IF stored.cutoff_ms = candidate.cutoff_ms
       AND (stored.window_start_ms, stored.pricing_revision, stored.attribution_revision, stored.partial,
            stored.unresolved_receipts, stored.summary, stored.samples)
       IS DISTINCT FROM
           (candidate.window_start_ms, candidate.pricing_revision, candidate.attribution_revision, candidate.partial,
            candidate.unresolved_receipts, candidate.summary, candidate.samples) THEN
        RAISE EXCEPTION USING ERRCODE = '23505', MESSAGE = 'Spend payload conflicts at the same cutoff';
    END IF;

    RETURN jsonb_build_object('cutoffMs', stored.cutoff_ms, 'publishedAt', stored.published_at);
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_spend(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_spend(jsonb) TO plow_writer;
GRANT SELECT ON plow_read.spend_latest, plow_read.spend_by_activity, plow_read.spend_by_day, plow_read.spend_receipts TO plow_reader;
