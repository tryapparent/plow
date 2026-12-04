ALTER TABLE plow_load.thread_critical_path ADD COLUMN operation text;

CREATE OR REPLACE VIEW plow_read.thread_critical_path AS
SELECT thread_key, classification, start_ms, end_ms, span_id, operation
FROM plow_load.thread_critical_path;

CREATE OR REPLACE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, plow_load SET temp_file_limit = '256MB' AS $$
DECLARE
    receipt jsonb;
BEGIN
    receipt := plow_load.store_trace_before_span_operations(batch);
    IF (receipt->>'cutoffMs')::bigint IS DISTINCT FROM (batch->>'cutoffMs')::bigint THEN
        RETURN receipt;
    END IF;

    -- Keep the enclosing thread JSON out of joins and their work files.
    WITH sections AS MATERIALIZED (
        SELECT thread->>'threadKey' AS thread_key, section.start AS start_ms, section."spanId" AS span_id, nullif(section.operation, '') AS operation
        FROM jsonb_array_elements(batch->'threads') AS thread
        CROSS JOIN LATERAL jsonb_to_recordset(thread->'criticalPath') AS section(start bigint, "spanId" text, operation text)
        WHERE section."spanId" IS NOT NULL
    )
    UPDATE plow_load.thread_critical_path AS stored
    SET span_id = sections.span_id, operation = sections.operation
    FROM sections
    WHERE stored.thread_key = sections.thread_key AND stored.start_ms = sections.start_ms
      AND (stored.span_id, stored.operation) IS DISTINCT FROM (sections.span_id, sections.operation)
      AND EXISTS (
          SELECT FROM plow_load.thread_trace_spans AS span
          WHERE span.thread_key = sections.thread_key AND span.id = sections.span_id
      );
    RETURN receipt;
END
$$;

CREATE OR REPLACE VIEW plow_read.span_operation_time AS
SELECT path.thread_key, span.id AS span_id, coalesce(path.operation, span.name) AS operation,
       path.start_ms, path.end_ms, span.start_ms AS span_start_ms, span.end_ms AS span_end_ms
FROM plow_read.thread_critical_path path
LEFT JOIN plow_read.thread_trace_spans span ON span.thread_key = path.thread_key AND span.id = path.span_id
WHERE path.classification NOT IN ('human_wait', 'scheduled_wait');
