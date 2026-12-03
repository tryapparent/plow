CREATE OR REPLACE VIEW plow_read.span_operation_spend AS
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
FULL JOIN matched USING (session_id, event_id, timestamp_ms)
WHERE coalesce(usage.estimated_usd_nano, 0) > 0
OFFSET 0;
