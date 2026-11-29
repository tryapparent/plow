CREATE TABLE plow_load.pr_cycle_time (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    cutoff_ms bigint NOT NULL,
    partial boolean NOT NULL,
    days jsonb NOT NULL CHECK (jsonb_typeof(days) = 'array' AND jsonb_array_length(days) = 28)
);

CREATE VIEW plow_read.pr_cycle_time AS
SELECT plow_load.timestamp_ms(day."dayMs") AS day_utc,
       day."mergedCount" AS merged_count,
       day."p50Ms" AS p50_ms, day."p90Ms" AS p90_ms, day."p95Ms" AS p95_ms,
       snapshot.partial,
       plow_load.timestamp_ms(snapshot.cutoff_ms) AS cutoff
FROM plow_load.pr_cycle_time snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.days) AS day(
    "dayMs" bigint, "mergedCount" bigint, "p50Ms" bigint, "p90Ms" bigint, "p95Ms" bigint
);

CREATE FUNCTION plow_load.publish_pr_cycle_time(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    stored plow_load.pr_cycle_time;
    input_cutoff bigint := (batch->>'cutoffMs')::bigint;
    input_partial boolean := (batch->>'partial')::boolean;
BEGIN
    INSERT INTO plow_load.pr_cycle_time AS publication (cutoff_ms, partial, days)
    VALUES (input_cutoff, input_partial, batch->'days')
    ON CONFLICT (singleton) DO UPDATE SET cutoff_ms = excluded.cutoff_ms,
        partial = excluded.partial, days = excluded.days
    WHERE publication.cutoff_ms < excluded.cutoff_ms;

    SELECT * INTO STRICT stored FROM plow_load.pr_cycle_time;
    IF stored.cutoff_ms = input_cutoff
       AND (stored.partial IS DISTINCT FROM input_partial OR stored.days IS DISTINCT FROM batch->'days') THEN
        RAISE EXCEPTION USING ERRCODE = '23505', MESSAGE = 'PR cycle time payload conflicts at the same cutoff';
    END IF;

    RETURN jsonb_build_object('cutoffMs', input_cutoff);
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_pr_cycle_time(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_pr_cycle_time(jsonb) TO plow_writer;
GRANT SELECT ON plow_read.pr_cycle_time TO plow_reader;
