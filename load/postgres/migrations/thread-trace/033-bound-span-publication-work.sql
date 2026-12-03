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
        SELECT thread->>'threadKey' AS thread_key, section.start AS start_ms, section."spanId" AS span_id
        FROM jsonb_array_elements(batch->'threads') AS thread
        CROSS JOIN LATERAL jsonb_to_recordset(thread->'criticalPath') AS section(start bigint, "spanId" text)
        WHERE section."spanId" IS NOT NULL
    )
    UPDATE plow_load.thread_critical_path AS stored
    SET span_id = sections.span_id
    FROM sections
    WHERE stored.thread_key = sections.thread_key AND stored.start_ms = sections.start_ms
      AND stored.span_id IS DISTINCT FROM sections.span_id
      AND EXISTS (
          SELECT FROM plow_load.thread_trace_spans AS span
          WHERE span.thread_key = sections.thread_key AND span.id = sections.span_id
      );
    RETURN receipt;
END
$$;
