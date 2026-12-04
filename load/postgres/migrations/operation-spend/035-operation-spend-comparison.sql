CREATE VIEW plow_load.operation_spend_inputs AS
SELECT bounds.window_start_ms, bounds.cutoff_ms, trace.cutoff_ms AS trace_cutoff_ms,
       spend.cutoff_ms AS spend_cutoff_ms, trace.partial OR spend.partial AS partial,
       spend.unresolved_receipts
FROM plow_read.span_operation_window bounds
CROSS JOIN plow_read.thread_trace_publication trace
CROSS JOIN plow_read.spend_latest spend;

CREATE TABLE plow_load.operation_spend_comparison (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    trace_cutoff_ms bigint NOT NULL,
    spend_cutoff_ms bigint NOT NULL,
    result jsonb NOT NULL
);

CREATE FUNCTION plow_load.read_operation_spend(batch jsonb) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, plow_load AS $$
    SELECT coalesce((
        SELECT jsonb_build_object(
            'mode', 'transform-operation-spend',
            'traceCutoffMs', input.trace_cutoff_ms,
            'spendCutoffMs', input.spend_cutoff_ms,
            'partial', input.partial,
            'evidence', CASE WHEN input.partial THEN '[]'::jsonb ELSE coalesce((
                SELECT jsonb_agg(jsonb_build_object(
                    'operation', receipt.operation, 'thread', receipt.thread_key, 'span', receipt.span_id,
                    'start', receipt.span_start_ms, 'amount', receipt.estimated_usd_nano))
                FROM plow_read.span_operation_spend receipt
                WHERE receipt.timestamp_ms >= input.window_start_ms AND receipt.timestamp_ms < input.cutoff_ms
                  AND receipt.operation IS NOT NULL AND receipt.operation <> ''
            ), '[]'::jsonb) END)
        FROM plow_load.operation_spend_inputs input
        WHERE NOT EXISTS (
            SELECT FROM plow_load.operation_spend_comparison stored
            WHERE (stored.trace_cutoff_ms, stored.spend_cutoff_ms) = (input.trace_cutoff_ms, input.spend_cutoff_ms)
        )
    ), 'null'::jsonb);
$$;

CREATE FUNCTION plow_load.publish_operation_spend(batch jsonb) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, plow_load AS $$
    WITH written AS (
        INSERT INTO plow_load.operation_spend_comparison AS stored (trace_cutoff_ms, spend_cutoff_ms, result)
        SELECT trace_cutoff_ms, spend_cutoff_ms, batch
        FROM plow_load.operation_spend_inputs
        WHERE trace_cutoff_ms = (batch->>'traceCutoffMs')::bigint
          AND spend_cutoff_ms = (batch->>'spendCutoffMs')::bigint
        ON CONFLICT (singleton) DO UPDATE
        SET trace_cutoff_ms = excluded.trace_cutoff_ms, spend_cutoff_ms = excluded.spend_cutoff_ms, result = excluded.result
        WHERE stored.trace_cutoff_ms <= excluded.trace_cutoff_ms AND stored.spend_cutoff_ms <= excluded.spend_cutoff_ms
          AND (stored.trace_cutoff_ms, stored.spend_cutoff_ms) <> (excluded.trace_cutoff_ms, excluded.spend_cutoff_ms)
        RETURNING 1
    )
    SELECT jsonb_build_object('published', EXISTS (SELECT FROM written));
$$;

CREATE VIEW plow_read.operation_spend_comparison AS
SELECT input.window_start_ms, input.cutoff_ms, input.partial, input.unresolved_receipts, stored.result
FROM plow_load.operation_spend_inputs input
LEFT JOIN plow_load.operation_spend_comparison stored USING (trace_cutoff_ms, spend_cutoff_ms);

REVOKE ALL ON FUNCTION plow_load.read_operation_spend(jsonb), plow_load.publish_operation_spend(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.read_operation_spend(jsonb), plow_load.publish_operation_spend(jsonb) TO plow_writer;
GRANT SELECT ON plow_read.operation_spend_comparison TO plow_reader;
