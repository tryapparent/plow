ALTER TABLE plow_load.thread_critical_path ADD COLUMN span_id text;

CREATE OR REPLACE VIEW plow_read.thread_critical_path AS
SELECT thread_key, classification, start_ms, end_ms, span_id FROM plow_load.thread_critical_path;

ALTER FUNCTION plow_load.publish_thread_traces(jsonb) RENAME TO store_trace_before_span_operations;
REVOKE EXECUTE ON FUNCTION plow_load.store_trace_before_span_operations(jsonb) FROM plow_writer;

CREATE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, plow_load AS $$
DECLARE
    receipt jsonb;
BEGIN
    receipt := plow_load.store_trace_before_span_operations(batch);
    IF (receipt->>'cutoffMs')::bigint IS DISTINCT FROM (batch->>'cutoffMs')::bigint THEN
        RETURN receipt;
    END IF;

    UPDATE plow_load.thread_critical_path AS stored
    SET span_id = span.id
    FROM jsonb_array_elements(batch->'threads') AS thread
    CROSS JOIN LATERAL jsonb_to_recordset(thread->'criticalPath') AS section(start bigint, "spanId" text)
    JOIN plow_load.thread_trace_spans AS span
      ON span.thread_key = thread->>'threadKey' AND span.id = section."spanId"
    WHERE stored.thread_key = span.thread_key AND stored.start_ms = section.start
      AND stored.span_id IS DISTINCT FROM span.id;
    RETURN receipt;
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_thread_traces(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_thread_traces(jsonb) TO plow_writer;

CREATE VIEW plow_read.span_operation_window AS
SELECT greatest(trace.window_start_ms, spend.window_start_ms, bounds.cutoff_ms - 86400000) AS window_start_ms,
       bounds.cutoff_ms, trace.partial OR trace.ci_partial AS time_partial,
       spend.partial AS spend_partial, spend.unresolved_receipts
FROM (VALUES (1)) AS seed(n)
LEFT JOIN plow_read.thread_trace_publication trace ON true
LEFT JOIN plow_read.spend_latest spend ON true
CROSS JOIN LATERAL (SELECT least(trace.cutoff_ms, spend.cutoff_ms) AS cutoff_ms) bounds
WHERE bounds.cutoff_ms > greatest(trace.window_start_ms, spend.window_start_ms);

CREATE VIEW plow_read.span_operation_time AS
SELECT path.thread_key, span.id AS span_id, span.name AS operation,
       path.start_ms, path.end_ms, span.start_ms AS span_start_ms, span.end_ms AS span_end_ms
FROM plow_read.thread_critical_path path
LEFT JOIN plow_read.thread_trace_spans span ON span.thread_key = path.thread_key AND span.id = path.span_id
WHERE path.classification NOT IN ('human_wait', 'scheduled_wait');

CREATE VIEW plow_read.span_operation_spend AS
WITH priced AS (
    SELECT DISTINCT session_id, event_id, timestamp_ms, estimated_usd_nano
    FROM plow_read.spend_receipts
    WHERE status = 'estimated' AND estimated_usd_nano > 0
), matched AS MATERIALIZED (
    SELECT receipt.session_id, receipt.event_id, receipt.timestamp_ms, receipt.thread_key, receipt.run_key,
           span.id AS span_id, span.name AS operation, span.start_ms AS span_start_ms, span.end_ms AS span_end_ms
    FROM plow_read.thread_run_spend_receipts receipt
    JOIN plow_read.thread_trace_spans span
      ON span.thread_key = receipt.thread_key
     AND span.id = 'codex:' || length(receipt.session_id) || ':' || receipt.session_id || (receipt.source_action->>'invocationId')
    WHERE receipt.status = 'estimated'
)
SELECT usage.session_id, usage.event_id, usage.timestamp_ms, usage.estimated_usd_nano,
       matched.thread_key, matched.run_key, matched.span_id, matched.operation, matched.span_start_ms, matched.span_end_ms
FROM priced usage
LEFT JOIN matched USING (session_id, event_id, timestamp_ms);

GRANT SELECT ON plow_read.span_operation_window, plow_read.span_operation_time, plow_read.span_operation_spend TO plow_reader;
