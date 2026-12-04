ALTER TABLE plow_load.thread_critical_path ADD COLUMN estimated boolean NOT NULL DEFAULT false;

CREATE OR REPLACE VIEW plow_read.thread_critical_path AS
SELECT thread_key, classification, start_ms, end_ms, span_id, operation, estimated
FROM plow_load.thread_critical_path;

CREATE OR REPLACE VIEW plow_read.span_operation_time AS
SELECT path.thread_key, span.id AS span_id, coalesce(path.operation, span.name) AS operation,
       path.start_ms, path.end_ms, span.start_ms AS span_start_ms, span.end_ms AS span_end_ms,
       path.estimated
FROM plow_read.thread_critical_path path
LEFT JOIN plow_read.thread_trace_spans span ON span.thread_key = path.thread_key AND span.id = path.span_id
WHERE path.classification NOT IN ('human_wait', 'scheduled_wait');

ALTER FUNCTION plow_load.publish_thread_traces(jsonb) RENAME TO store_trace_before_command_estimates;
REVOKE EXECUTE ON FUNCTION plow_load.store_trace_before_command_estimates(jsonb) FROM plow_writer;

CREATE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, plow_load SET temp_file_limit = '256MB' AS $$
DECLARE
    receipt jsonb;
BEGIN
    receipt := plow_load.store_trace_before_command_estimates(batch);
    IF (receipt->>'cutoffMs')::bigint IS DISTINCT FROM (batch->>'cutoffMs')::bigint THEN
        RETURN receipt;
    END IF;

    WITH estimates AS MATERIALIZED (
        SELECT thread->>'threadKey' AS thread_key, section.start AS start_ms, section."spanId" AS span_id
        FROM jsonb_array_elements(batch->'threads') AS thread
        CROSS JOIN LATERAL jsonb_to_recordset(thread->'criticalPath') AS section(start bigint, "spanId" text, estimated boolean)
        WHERE section.estimated
    )
    UPDATE plow_load.thread_critical_path AS path
    SET estimated = true
    FROM estimates
    WHERE (path.thread_key, path.start_ms, path.span_id) = (estimates.thread_key, estimates.start_ms, estimates.span_id)
      AND NOT path.estimated;
    RETURN receipt;
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_thread_traces(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_thread_traces(jsonb) TO plow_writer;
