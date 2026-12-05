ALTER TABLE plow_load.thread_trace_threads ADD COLUMN timing_gap_windows jsonb;

CREATE OR REPLACE VIEW plow_read.thread_trace_threads AS
SELECT thread_key, unknown, timing_gaps, timing_gap_windows FROM plow_load.thread_trace_threads;

ALTER FUNCTION plow_load.publish_thread_traces(jsonb) RENAME TO store_trace_before_gap_windows;
REVOKE EXECUTE ON FUNCTION plow_load.store_trace_before_gap_windows(jsonb) FROM plow_writer;

CREATE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, plow_load SET temp_file_limit = '256MB' AS $$
DECLARE
    receipt jsonb;
BEGIN
    receipt := plow_load.store_trace_before_gap_windows(batch);
    IF (receipt->>'cutoffMs')::bigint IS DISTINCT FROM (batch->>'cutoffMs')::bigint THEN
        RETURN receipt;
    END IF;

    IF EXISTS (
        SELECT FROM jsonb_array_elements(batch->'threads') AS thread
        WHERE thread ? 'timingGapWindows'
          AND CASE WHEN jsonb_typeof(thread->'timingGapWindows') <> 'array' THEN true
              WHEN (thread->>'unknown')::bigint > 64 THEN
                   thread->'timingGapWindows' <> '[{"fromMs":0,"toMs":0}]'::jsonb
              ELSE jsonb_array_length(thread->'timingGapWindows') <> (thread->>'unknown')::bigint END
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Timing gap windows do not match the published count';
    END IF;

    IF EXISTS (
        SELECT FROM jsonb_array_elements(batch->'threads') AS thread
        CROSS JOIN LATERAL jsonb_array_elements(thread->'timingGapWindows') AS gap
        WHERE jsonb_typeof(gap) <> 'object'
           OR gap - ARRAY['fromMs', 'toMs'] <> '{}'::jsonb
           OR jsonb_typeof(gap->'fromMs') IS DISTINCT FROM 'number'
           OR jsonb_typeof(gap->'toMs') IS DISTINCT FROM 'number'
           OR coalesce(gap->>'fromMs', '') !~ '^(0|[1-9][0-9]{0,14})$'
           OR coalesce(gap->>'toMs', '') !~ '^(0|[1-9][0-9]{0,14})$'
           OR (gap->'toMs' <> '0'::jsonb AND gap->'fromMs' >= gap->'toMs')
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid timing gap window';
    END IF;

    UPDATE plow_load.thread_trace_threads AS stored
    SET timing_gap_windows = thread->'timingGapWindows'
    FROM jsonb_array_elements(batch->'threads') AS thread
    WHERE stored.thread_key = thread->>'threadKey'
      AND stored.timing_gap_windows IS DISTINCT FROM thread->'timingGapWindows';
    RETURN receipt;
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_thread_traces(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_thread_traces(jsonb) TO plow_writer;
