-- The native transform establishes the exact run and receipt identity for
-- a provider clock. Keep the legacy clock for pricing and source drill-down.
CREATE OR REPLACE VIEW plow_load.model_receipt_inputs AS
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
        status text, "usageGap" boolean, "sourceAction" jsonb, "sourceResponse" jsonb, reference jsonb, "sourceCharge" jsonb
    )
    WHERE receipt."timestampMs" >= slice.from_ms AND receipt."timestampMs" < slice.to_ms
), marked AS MATERIALIZED (
    SELECT *, CASE WHEN "sourceResponse"->>'timestampNs' ~ '^[0-9]{7,19}$'
                    THEN div(("sourceResponse"->>'timestampNs')::numeric, 1000000)::bigint END AS response_ms,
           CASE WHEN "sourceCharge"->>'timestampNs' ~ '^[0-9]{7,19}$'
                    THEN div(("sourceCharge"->>'timestampNs')::numeric, 1000000)::bigint END AS charge_ms
    FROM current_receipts
), with_model AS (
    SELECT DISTINCT "sessionId", "eventId" FROM marked WHERE response_ms IS NOT NULL OR charge_ms IS NOT NULL
)
SELECT marked."sessionId", marked."eventId", marked."timestampMs", marked."estimatedUsdNano",
       status, "usageGap", "sourceAction", "sourceResponse", reference, cutoff_ms, response_ms,
       "sourceCharge", charge_ms
FROM marked JOIN with_model USING ("sessionId", "eventId");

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
                    'sourceResponse', receipt."sourceResponse") ||
                    CASE WHEN receipt.charge_ms IS NULL THEN '{}'::jsonb
                         ELSE jsonb_build_object('chargeMs', receipt.charge_ms, 'sourceCharge', receipt."sourceCharge") END)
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

CREATE VIEW plow_read.operation_charge_clocks AS
SELECT charge.*
FROM plow_load.operation_spend_comparison stored
JOIN plow_load.thread_trace_publication trace ON trace.cutoff_ms = stored.trace_cutoff_ms
JOIN plow_load.spend spend ON spend.cutoff_ms = stored.spend_cutoff_ms
CROSS JOIN LATERAL jsonb_to_recordset(stored.result->'chargeClocks') AS charge(
    "threadKey" text, "runKey" text, "sessionId" text, "eventId" text,
    "timestampMs" bigint, "chargeMs" bigint, "sourceCharge" jsonb
);

GRANT SELECT ON plow_read.operation_charge_clocks TO plow_reader;

CREATE OR REPLACE VIEW plow_read.span_operation_spend AS
WITH models AS MATERIALIZED (SELECT * FROM plow_read.operation_model_spend),
charges AS MATERIALIZED (SELECT * FROM plow_read.operation_charge_clocks), priced AS (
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
), attributed AS (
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
)
SELECT attributed.*, coalesce(charge."chargeMs", attributed.timestamp_ms) AS attribution_ms
FROM attributed LEFT JOIN charges charge
  ON (charge."threadKey", charge."runKey", charge."sessionId", charge."eventId", charge."timestampMs")
   = (attributed.thread_key, attributed.run_key, attributed.session_id, attributed.event_id, attributed.timestamp_ms)
OFFSET 0;

CREATE OR REPLACE VIEW plow_read.span_operation_spend_allocated AS
SELECT receipt.session_id, receipt.event_id, receipt.timestamp_ms, receipt.thread_key, receipt.run_key,
       receipt.span_id, receipt.span_start_ms, receipt.span_end_ms,
       share.operation, share.allocated, share.estimated_usd_nano, receipt.attribution_ms
FROM plow_read.span_operation_spend receipt
CROSS JOIN LATERAL plow_read.allocate_operation_receipt(
    receipt.thread_key, receipt.span_id, receipt.operation, receipt.estimated_usd_nano
) share;

