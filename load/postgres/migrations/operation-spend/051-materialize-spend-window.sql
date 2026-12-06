-- Compute the retained clock once for each read of the current publication.
-- Inlining the expression in receipt and PR joins can decode the large
-- operationHistory JSON again for every joined row.
CREATE OR REPLACE VIEW plow_read.operation_spend_publication AS
WITH retained AS MATERIALIZED (
    SELECT CASE WHEN summary->'operationHistory'->'partial' = 'false'::jsonb
                  AND summary->'operationHistory'->'cutoffMs' = to_jsonb(window_start_ms)
                  AND jsonb_typeof(summary->'operationHistory'->'samples') = 'array'
                  AND summary->'operationHistory'->>'windowStartMs' ~ '^[0-9]{1,15}$'
                  AND (summary->'operationHistory'->>'windowStartMs')::bigint < window_start_ms
                  AND cutoff_ms - (summary->'operationHistory'->>'windowStartMs')::bigint <= 172800000
                THEN (summary->'operationHistory'->>'windowStartMs')::bigint
                ELSE window_start_ms END AS window_start_ms,
           cutoff_ms, partial, unresolved_receipts, pricing_revision, attribution_revision
    FROM plow_load.spend
)
SELECT window_start_ms, cutoff_ms, partial, unresolved_receipts, pricing_revision, attribution_revision
FROM retained;
