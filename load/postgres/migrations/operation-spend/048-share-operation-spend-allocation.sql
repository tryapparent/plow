-- Expose the prepared partition for one matched receipt. Apply the same
-- integer shares in cohort aggregations and in the receipt-scoped drill-down.
CREATE VIEW plow_read.operation_spend_parts AS
SELECT thread_key, span_id, from_part, to_part, operation, allocated
FROM plow_load.thread_trace_spend_parts;

CREATE FUNCTION plow_read.allocate_operation_receipt(
    receipt_thread text, receipt_span text, receipt_operation text, nanodollars bigint
) RETURNS TABLE (operation text, allocated boolean, estimated_usd_nano numeric)
LANGUAGE sql STABLE SECURITY INVOKER AS $$
    SELECT coalesce(part.operation, receipt_operation), coalesce(part.allocated, false),
           CASE WHEN part.span_id IS NULL THEN nanodollars::numeric
                ELSE div(nanodollars::numeric * part.to_part, 1000000000)
                   - div(nanodollars::numeric * part.from_part, 1000000000)
           END
    FROM (VALUES (1)) seed(n)
    LEFT JOIN plow_read.operation_spend_parts part
      ON (part.thread_key, part.span_id) = (receipt_thread, receipt_span)
$$;

CREATE OR REPLACE VIEW plow_read.span_operation_spend_allocated AS
SELECT receipt.session_id, receipt.event_id, receipt.timestamp_ms, receipt.thread_key, receipt.run_key,
       receipt.span_id, receipt.span_start_ms, receipt.span_end_ms,
       share.operation, share.allocated, share.estimated_usd_nano
FROM plow_read.span_operation_spend receipt
CROSS JOIN LATERAL plow_read.allocate_operation_receipt(
    receipt.thread_key, receipt.span_id, receipt.operation, receipt.estimated_usd_nano
) share;

GRANT SELECT ON plow_read.operation_spend_parts TO plow_reader;
GRANT EXECUTE ON FUNCTION plow_read.allocate_operation_receipt(text, text, text, bigint) TO plow_reader;
