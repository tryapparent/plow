ALTER TABLE plow_load.thread_trace_publication
    ADD COLUMN run_bindings jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(run_bindings) = 'array');

ALTER FUNCTION plow_load.publish_thread_traces(jsonb) RENAME TO store_trace_before_run_bindings;
REVOKE EXECUTE ON FUNCTION plow_load.store_trace_before_run_bindings(jsonb) FROM plow_writer;

CREATE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, plow_load AS $$
DECLARE
    receipt jsonb := plow_load.store_trace_before_run_bindings(batch);
BEGIN
    IF (receipt->>'cutoffMs')::bigint = (batch->>'cutoffMs')::bigint THEN
        UPDATE plow_load.thread_trace_publication
        SET run_bindings = coalesce(batch->'runBindings', '[]'::jsonb)
        WHERE cutoff_ms = (batch->>'cutoffMs')::bigint
          AND run_bindings IS DISTINCT FROM coalesce(batch->'runBindings', '[]'::jsonb);
    END IF;
    RETURN receipt;
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_thread_traces(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_thread_traces(jsonb) TO plow_writer;

CREATE VIEW plow_load.model_receipt_inputs AS
WITH current_receipts AS MATERIALIZED (
    SELECT DISTINCT receipt.*, snapshot.cutoff_ms
    FROM plow_load.spend snapshot
    JOIN plow_read.operation_spend_publication retained USING (cutoff_ms)
    CROSS JOIN LATERAL (
        VALUES (snapshot.samples, snapshot.window_start_ms, snapshot.cutoff_ms),
            (CASE WHEN retained.window_start_ms < snapshot.window_start_ms
                  THEN snapshot.summary->'operationHistory'->'samples' ELSE '[]'::jsonb END,
             retained.window_start_ms, snapshot.window_start_ms)
    ) AS slice(samples, from_ms, to_ms)
    CROSS JOIN LATERAL jsonb_to_recordset(slice.samples) AS receipt(
        "sessionId" text, "eventId" text, "timestampMs" bigint, "estimatedUsdNano" bigint,
        status text, "usageGap" boolean, "sourceAction" jsonb, "sourceResponse" jsonb, reference jsonb
    )
    WHERE receipt."timestampMs" >= slice.from_ms AND receipt."timestampMs" < slice.to_ms
), marked AS MATERIALIZED (
    SELECT *, CASE WHEN "sourceResponse"->>'timestampNs' ~ '^[0-9]{7,19}$'
                    THEN div(("sourceResponse"->>'timestampNs')::numeric, 1000000)::bigint END AS response_ms
    FROM current_receipts
), with_model AS (
    SELECT DISTINCT "sessionId", "eventId" FROM marked WHERE response_ms IS NOT NULL
)
SELECT marked.* FROM marked JOIN with_model USING ("sessionId", "eventId");

CREATE OR REPLACE FUNCTION plow_load.read_operation_spend(batch jsonb) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, plow_load SET jit = off AS $$
    SELECT coalesce((
        SELECT jsonb_build_object(
            'mode', 'transform-operation-spend',
            'traceCutoffMs', input.trace_cutoff_ms,
            'spendCutoffMs', input.spend_cutoff_ms,
            'partial', input.partial,
            'comparisonWindowStartMs', input.window_start_ms,
            'modelWindowStartMs', greatest(trace.window_start_ms, retained.window_start_ms),
            'modelCutoffMs', input.cutoff_ms,
            'runBindings', trace.run_bindings,
            'evidence', CASE WHEN input.partial THEN '[]'::jsonb ELSE coalesce((
                SELECT jsonb_agg(jsonb_build_object(
                    'operation', receipt.operation, 'thread', receipt.thread_key, 'span', receipt.span_id,
                    'start', receipt.span_start_ms, 'amount', receipt.estimated_usd_nano))
                FROM plow_read.span_operation_spend receipt
                WHERE receipt.timestamp_ms >= input.window_start_ms AND receipt.timestamp_ms < input.cutoff_ms
                  AND receipt.operation IS NOT NULL AND receipt.operation <> ''
            ), '[]'::jsonb) END,
            'modelReceipts', CASE WHEN input.partial OR trace.run_bindings = '[]'::jsonb THEN '[]'::jsonb ELSE coalesce((
                SELECT jsonb_agg(jsonb_build_object(
                    'sessionId', receipt."sessionId", 'eventId', receipt."eventId", 'timestampMs', receipt."timestampMs",
                    'estimatedUsdNano', receipt."estimatedUsdNano", 'responseMs', receipt.response_ms,
                    'status', receipt.status, 'usageGap', receipt."usageGap", 'hasAction', receipt."sourceAction" IS NOT NULL,
                    'sourceResponse', receipt."sourceResponse"))
                FROM plow_load.model_receipt_inputs receipt WHERE receipt.cutoff_ms = input.spend_cutoff_ms
            ), '[]'::jsonb) END)
        FROM plow_load.operation_spend_inputs input
        JOIN plow_load.thread_trace_publication trace ON trace.cutoff_ms = input.trace_cutoff_ms
        JOIN plow_read.operation_spend_publication retained ON retained.cutoff_ms = input.spend_cutoff_ms
        WHERE NOT EXISTS (
            SELECT FROM plow_load.operation_spend_comparison stored
            WHERE (stored.trace_cutoff_ms, stored.spend_cutoff_ms) = (input.trace_cutoff_ms, input.spend_cutoff_ms)
        )
    ), 'null'::jsonb);
$$;

CREATE VIEW plow_read.operation_model_spend AS
SELECT model.*
FROM plow_load.operation_spend_comparison stored
JOIN plow_load.thread_trace_publication trace ON trace.cutoff_ms = stored.trace_cutoff_ms
JOIN plow_load.spend spend ON spend.cutoff_ms = stored.spend_cutoff_ms
CROSS JOIN LATERAL jsonb_to_recordset(stored.result->'modelAllocations') AS model(
    "threadKey" text, "runKey" text, "sessionId" text, "eventId" text,
    "timestampMs" bigint, "estimatedUsdNano" bigint, "responseMs" bigint, operation text, "sourceResponse" jsonb
);

GRANT SELECT ON plow_read.operation_model_spend TO plow_reader;

CREATE OR REPLACE VIEW plow_read.span_operation_spend AS
WITH models AS MATERIALIZED (SELECT * FROM plow_read.operation_model_spend), priced AS (
    SELECT DISTINCT session_id, event_id, timestamp_ms, estimated_usd_nano
    FROM plow_read.operation_spend_receipts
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
  AND NOT EXISTS (
      SELECT FROM models model
      WHERE (model."sessionId", model."eventId", model."timestampMs") = (usage.session_id, usage.event_id, usage.timestamp_ms)
  )
UNION ALL
SELECT model."sessionId", model."eventId", model."timestampMs", model."estimatedUsdNano",
       model."threadKey", model."runKey", model."runKey", model.operation, model."responseMs", model."responseMs"
FROM models model
OFFSET 0;
