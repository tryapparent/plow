ALTER TABLE plow_load.thread_trace_threads ADD COLUMN timing_gaps jsonb;

CREATE OR REPLACE VIEW plow_read.thread_trace_threads AS
SELECT thread_key, unknown, timing_gaps FROM plow_load.thread_trace_threads;

ALTER FUNCTION plow_load.publish_thread_traces(jsonb) RENAME TO store_trace_with_diagnostics;
REVOKE EXECUTE ON FUNCTION plow_load.store_trace_with_diagnostics(jsonb) FROM plow_writer;

CREATE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, plow_load AS $$
DECLARE
    receipt jsonb;
BEGIN
    receipt := plow_load.store_trace_with_diagnostics(batch);
    IF (receipt->>'cutoffMs')::bigint IS DISTINCT FROM (batch->>'cutoffMs')::bigint THEN
        RETURN receipt;
    END IF;

    IF EXISTS (
        SELECT FROM jsonb_array_elements(batch->'threads') AS thread
        WHERE thread ? 'timingGaps'
          AND CASE WHEN jsonb_typeof(thread->'timingGaps') = 'array'
                   THEN jsonb_array_length(thread->'timingGaps') > 16 ELSE true END
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid thread timing gaps';
    END IF;

    IF EXISTS (
        SELECT FROM jsonb_array_elements(batch->'threads') AS thread
        CROSS JOIN LATERAL jsonb_array_elements(thread->'timingGaps') AS gap
        WHERE jsonb_typeof(gap) <> 'object'
           OR gap - ARRAY['reason', 'count'] <> '{}'::jsonb
           OR coalesce(gap->>'reason', '') !~ '^((run|operation|github_actions_(attempt|job|step))_(missing_clock|reversed_clocks)|codex_(conflicting_receipts|conflicting_clocks|missing_clocks|missing_request|missing_result|reversed_clocks))$'
           OR jsonb_typeof(gap->'count') IS DISTINCT FROM 'number'
           OR coalesce(gap->>'count', '') !~ '^[1-9][0-9]{0,14}$'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid thread timing gap reason or count';
    END IF;

    IF EXISTS (
        SELECT FROM jsonb_array_elements(batch->'threads') AS thread
        CROSS JOIN LATERAL (
            SELECT coalesce(sum((gap->>'count')::bigint), 0) AS total,
                   count(DISTINCT gap->>'reason') AS unique_reasons
            FROM jsonb_array_elements(thread->'timingGaps') AS gap
        ) AS breakdown
        WHERE thread ? 'timingGaps'
          AND (breakdown.total IS DISTINCT FROM (thread->>'unknown')::bigint
               OR breakdown.unique_reasons <> jsonb_array_length(thread->'timingGaps'))
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Thread timing gaps do not match the published count';
    END IF;

    UPDATE plow_load.thread_trace_threads AS stored
    SET timing_gaps = thread->'timingGaps'
    FROM jsonb_array_elements(batch->'threads') AS thread
    WHERE stored.thread_key = thread->>'threadKey'
      AND stored.timing_gaps IS DISTINCT FROM thread->'timingGaps';
    RETURN receipt;
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_thread_traces(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_thread_traces(jsonb) TO plow_writer;
