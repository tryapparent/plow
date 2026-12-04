CREATE TABLE plow_load.thread_trace_command_stages (
    thread_key text NOT NULL,
    span_id text NOT NULL,
    outline text NOT NULL CHECK (octet_length(outline) BETWEEN 1 AND 8192),
    PRIMARY KEY (thread_key, span_id),
    FOREIGN KEY (thread_key, span_id) REFERENCES plow_load.thread_trace_spans (thread_key, id) ON DELETE CASCADE
);

CREATE VIEW plow_read.thread_trace_command_stages AS
SELECT thread_key, span_id, outline FROM plow_load.thread_trace_command_stages;

GRANT SELECT ON plow_read.thread_trace_command_stages TO plow_reader;

ALTER FUNCTION plow_load.publish_thread_traces(jsonb) RENAME TO store_trace_before_command_stages;
REVOKE EXECUTE ON FUNCTION plow_load.store_trace_before_command_stages(jsonb) FROM plow_writer;

CREATE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, plow_load AS $$
DECLARE
    receipt jsonb;
BEGIN
    receipt := plow_load.store_trace_before_command_stages(batch);
    IF (receipt->>'cutoffMs')::bigint IS DISTINCT FROM (batch->>'cutoffMs')::bigint THEN
        RETURN receipt;
    END IF;

    INSERT INTO plow_load.thread_trace_command_stages (thread_key, span_id, outline)
    SELECT thread->>'threadKey', stage."spanId", stage.outline
    FROM jsonb_array_elements(batch->'threads') AS thread
    CROSS JOIN LATERAL jsonb_to_recordset(thread->'commandStages') AS stage("spanId" text, outline text)
    ON CONFLICT (thread_key, span_id) DO NOTHING;

    RETURN receipt;
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_thread_traces(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_thread_traces(jsonb) TO plow_writer;
