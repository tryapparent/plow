CREATE TABLE plow_load.critical_path_summary (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    window_start_ms bigint NOT NULL CHECK (window_start_ms >= 0),
    cutoff_ms bigint NOT NULL CHECK (cutoff_ms - window_start_ms = 604800000),
    partial boolean NOT NULL,
    ci_partial boolean NOT NULL,
    summary jsonb NOT NULL,
    published_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE VIEW plow_read.critical_path_summary AS
SELECT window_start_ms, cutoff_ms, partial, ci_partial, summary->'total' AS total, published_at
FROM plow_load.critical_path_summary;

CREATE VIEW plow_read.critical_path_by_activity AS
SELECT publication.cutoff_ms, row.classification, row."durationMs" AS duration_ms
FROM plow_load.critical_path_summary publication
CROSS JOIN LATERAL jsonb_to_recordset(publication.summary->'categories') AS row(classification text, "durationMs" bigint);

CREATE VIEW plow_read.model_call_share_series AS
SELECT publication.cutoff_ms, row."timestampMs" AS timestamp_ms,
       (row.cumulative->>'durationMs')::bigint AS duration_ms, (row.cumulative->>'modelMs')::bigint AS model_ms
FROM plow_load.critical_path_summary publication
CROSS JOIN LATERAL jsonb_to_recordset(publication.summary->'points') AS row("timestampMs" bigint, cumulative jsonb);

CREATE FUNCTION plow_load.publish_critical_path_summary(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    stored plow_load.critical_path_summary;
    candidate plow_load.critical_path_summary;
BEGIN
    candidate.window_start_ms := (batch->>'windowStartMs')::bigint;
    candidate.cutoff_ms := (batch->>'cutoffMs')::bigint;
    candidate.partial := (batch->>'partial')::boolean;
    candidate.ci_partial := (batch->>'ciPartial')::boolean;
    candidate.summary := batch->'summary';

    IF (batch->>'version')::integer IS DISTINCT FROM 1
       OR jsonb_typeof(candidate.summary->'total') IS DISTINCT FROM 'object'
       OR jsonb_typeof(candidate.summary->'categories') IS DISTINCT FROM 'array'
       OR jsonb_typeof(candidate.summary->'points') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid critical path summary publication';
    END IF;

    INSERT INTO plow_load.critical_path_summary AS publication (window_start_ms, cutoff_ms, partial, ci_partial, summary)
    VALUES (candidate.window_start_ms, candidate.cutoff_ms, candidate.partial, candidate.ci_partial, candidate.summary)
    ON CONFLICT (singleton) DO UPDATE SET
        window_start_ms = excluded.window_start_ms, cutoff_ms = excluded.cutoff_ms, partial = excluded.partial,
        ci_partial = excluded.ci_partial, summary = excluded.summary, published_at = excluded.published_at
    WHERE publication.cutoff_ms < excluded.cutoff_ms;

    SELECT * INTO STRICT stored FROM plow_load.critical_path_summary;
    IF stored.cutoff_ms = candidate.cutoff_ms
       AND (stored.partial, stored.ci_partial, stored.summary)
       IS DISTINCT FROM (candidate.partial, candidate.ci_partial, candidate.summary) THEN
        RAISE EXCEPTION USING ERRCODE = '23505', MESSAGE = 'Critical path summary conflicts at the same cutoff';
    END IF;

    RETURN jsonb_build_object('cutoffMs', stored.cutoff_ms, 'publishedAt', stored.published_at);
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_critical_path_summary(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_critical_path_summary(jsonb) TO plow_writer;
GRANT SELECT ON plow_read.critical_path_summary, plow_read.critical_path_by_activity, plow_read.model_call_share_series TO plow_reader;
