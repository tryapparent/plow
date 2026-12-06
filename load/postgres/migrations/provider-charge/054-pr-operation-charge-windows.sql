-- The independently priced PR window and its operation receipts use the
-- same observed charge clock. Count and deduplicate by the original receipt.
CREATE OR REPLACE FUNCTION plow_read.pr_overview_operations(scope text, preceding text, requested_unit text)
RETURNS TABLE (merge_rank bigint, operation text, unit text, amount numeric,
    observations bigint, complete boolean, "from" bigint, "to" bigint, thread_key text)
LANGUAGE sql STABLE SECURITY INVOKER SET jit = off AS $$
    WITH prs AS MATERIALIZED (SELECT * FROM plow_read.pr_overview(scope, preceding)),
    -- The prepared sample carries Bend2's reconciled merge SHA. Match the
    -- published CI attempt identity before clipping against the PR cohort.
    exact_merges AS MATERIALIZED (
        SELECT p."threadKey" AS thread_key, p."mergeSha" AS sha,
               min(p."prNumber") AS pr_number, min(p."mergedMs") AS merged_ms
        FROM plow_read.pr_merge_identity p
        WHERE p.repository = scope AND p."mergeSha" ~ '^[0-9a-f]{40}$'
          AND p."threadKey" IS NOT NULL AND p."mergedMs" IS NOT NULL
          AND requested_unit IN ('investigation', 'investigation_estimated', 'investigation_missing')
        GROUP BY 1,2
        HAVING count(*) = 1
    ), clipped AS (
        SELECT pr.merge_rank, pr.complete_time, pr.thread_key, t.span_id, t.investigation,
               t.classification, t.operation, t.estimated,
               greatest(pr.trace_start_ms, t.start_ms,
                   CASE WHEN landed.pr_number IS NULL THEN pr.scope_start_ms ELSE pr.merged_ms END) AS from_ms,
               least(pr.trace_cutoff_ms, t.end_ms,
                   CASE WHEN landed.pr_number IS NULL THEN pr.merged_ms ELSE pr.trace_cutoff_ms END) AS to_ms
        FROM prs pr JOIN plow_read.span_operation_time t ON t.thread_key = pr.thread_key
        LEFT JOIN exact_merges landed ON landed.thread_key = t.thread_key
          AND t.classification IN ('ci_execution', 'ci_queue')
          AND starts_with(regexp_replace(t.span_id, '^queue:', ''), 'ci:' || length(scope)::text || ':' || scope)
          AND landed.sha = right(split_part(t.span_id, '/job/', 1), 40)
          AND t.start_ms >= landed.merged_ms
        WHERE pr.trace_cutoff_ms IS NOT NULL
          AND (landed.pr_number = pr.pr_number OR (landed.pr_number IS NULL AND pr.scope_start_ms IS NOT NULL))
    )
    SELECT t.merge_rank,
           CASE WHEN requested_unit = 'investigation_missing' THEN t.classification
                WHEN requested_unit IN ('investigation', 'investigation_estimated') THEN t.investigation
                ELSE coalesce(t.operation, 'Time without a span') END AS operation,
           requested_unit, sum(t.to_ms - t.from_ms), count(DISTINCT t.span_id), t.complete_time,
           min(t.from_ms), max(t.to_ms), t.thread_key
    FROM clipped t
    WHERE t.to_ms > t.from_ms AND CASE requested_unit
        WHEN 'time' THEN true
        WHEN 'estimated_time' THEN t.estimated
        WHEN 'investigation' THEN t.investigation IS NOT NULL
        WHEN 'investigation_estimated' THEN t.investigation IS NOT NULL AND t.estimated
        WHEN 'investigation_missing' THEN t.investigation IS NULL
        ELSE false
      END
    GROUP BY t.merge_rank, 2, t.complete_time, t.thread_key
    UNION ALL
    SELECT pr.merge_rank, s.operation, 'spend',
           sum(s.estimated_usd_nano), count(DISTINCT (s.session_id, s.event_id, s.timestamp_ms)), pr.spend_window_complete,
           min(least(s.attribution_ms, s.span_start_ms)), max(greatest(s.attribution_ms + 1, s.span_end_ms)), pr.thread_key
    FROM prs pr JOIN plow_read.span_operation_spend_allocated s ON s.thread_key = pr.thread_key
      AND pr.scope_start_ms IS NOT NULL AND pr.spend_cutoff_ms IS NOT NULL AND s.operation IS NOT NULL
      AND s.attribution_ms >= greatest(pr.scope_start_ms, pr.spend_start_ms)
      AND s.attribution_ms < least(pr.merged_ms, pr.spend_cutoff_ms)
    WHERE requested_unit = 'spend' AND s.estimated_usd_nano > 0
    GROUP BY pr.merge_rank, s.operation, pr.spend_window_complete, pr.thread_key
$$;

CREATE OR REPLACE FUNCTION plow_read.pr_overview_spend_coverage(scope text, preceding text)
RETURNS TABLE (merge_rank bigint, complete_spend boolean)
LANGUAGE sql STABLE SECURITY INVOKER SET jit = off AS $$
    WITH prs AS MATERIALIZED (SELECT * FROM plow_read.pr_overview(scope, preceding)), assigned AS (
        SELECT pr.merge_rank, sum(receipt.estimated_usd_nano) AS amount,
               count(DISTINCT (receipt.session_id, receipt.event_id, receipt.timestamp_ms)) AS receipts
        FROM prs pr JOIN plow_read.span_operation_spend_allocated receipt ON receipt.thread_key = pr.thread_key
          AND receipt.attribution_ms >= pr.scope_start_ms AND receipt.attribution_ms < pr.merged_ms
        WHERE pr.spend_window_complete AND receipt.operation IS NOT NULL AND receipt.estimated_usd_nano > 0
        GROUP BY pr.merge_rank
    )
    SELECT pr.merge_rank, pr.spend_window_complete
      AND coalesce(assigned.amount, 0) = pr.operation_spend_target_nano
      AND (pr.operation_spend_target_receipts IS NULL OR coalesce(assigned.receipts, 0) = pr.operation_spend_target_receipts)
    FROM prs pr LEFT JOIN assigned USING (merge_rank)
$$;

CREATE OR REPLACE FUNCTION plow_read.operation_span_details(
    requested_start_ms bigint, requested_end_ms bigint, requested_thread text, requested_run text, requested_operation text
) RETURNS TABLE (
    "Operation" text, "Started (UTC)" timestamptz, "Tool or wait target" text, "Credited time" bigint,
    "Full duration" bigint, "Estimated API cost" double precision, "Span" text,
    "_thread" text, "_from" bigint, "_to" bigint, "_span" text, "_color" integer, "Estimated time" bigint
)
LANGUAGE sql STABLE SECURITY INVOKER SET jit = off AS $$
WITH RECURSIVE bounds AS (
  SELECT greatest(window_start_ms, requested_start_ms) AS window_start_ms,
         least(cutoff_ms, requested_end_ms) AS cutoff_ms
  FROM plow_read.span_operation_window
  WHERE least(cutoff_ms, requested_end_ms) > greatest(window_start_ms, requested_start_ms)
), owned(id) AS (
  SELECT id FROM plow_read.thread_trace_spans
  WHERE thread_key = requested_thread AND id = split_part(requested_run, '|', 2) AND parent = '' AND source = 't3_history'
  UNION
  SELECT child.id FROM plow_read.thread_trace_spans child JOIN owned parent ON child.parent = parent.id
  WHERE child.thread_key = requested_thread
), contributions AS (
SELECT CASE WHEN t.investigation = requested_operation THEN t.investigation
            ELSE coalesce(t.operation, 'Time without a span') END AS operation,
       t.thread_key, t.span_id, t.span_start_ms, t.span_end_ms,
       bool_or(stages.span_id IS NOT NULL) AS compound,
       sum(least(t.end_ms, b.cutoff_ms) - greatest(t.start_ms, b.window_start_ms))::bigint AS credited_ms,
       sum(least(t.end_ms, b.cutoff_ms) - greatest(t.start_ms, b.window_start_ms)) FILTER (WHERE t.estimated)::bigint AS estimated_ms
FROM plow_read.span_operation_time t JOIN bounds b
  ON t.end_ms > b.window_start_ms AND t.start_ms < b.cutoff_ms
LEFT JOIN plow_read.thread_trace_command_stages stages ON (stages.thread_key, stages.span_id) = (t.thread_key, t.span_id)
WHERE (requested_thread = '' OR t.thread_key = requested_thread)
  AND (requested_run = '' OR t.span_id IN (SELECT id FROM owned))
GROUP BY 1, t.thread_key, t.span_id, t.span_start_ms, t.span_end_ms
), receipts AS (
SELECT s.*, false AS allocated
FROM plow_read.span_operation_spend s JOIN bounds b
  ON s.attribution_ms >= b.window_start_ms AND s.attribution_ms < b.cutoff_ms
WHERE (requested_thread = '' OR s.thread_key = requested_thread)
  AND (requested_run = '' OR s.run_key = split_part(requested_run, '|', 2))
), operation_receipts AS (
  SELECT r.thread_key, r.span_id, a.operation, r.span_start_ms, r.span_end_ms, a.estimated_usd_nano, a.allocated
  FROM receipts r
  CROSS JOIN LATERAL plow_read.allocate_operation_receipt(r.thread_key, r.span_id, r.operation, r.estimated_usd_nano) a
  WHERE requested_operation <> 'plow:all' AND a.operation = requested_operation AND a.estimated_usd_nano > 0
), spend_rows AS (
  SELECT * FROM operation_receipts
  UNION ALL
  SELECT r.thread_key, r.span_id, r.operation, r.span_start_ms, r.span_end_ms, r.estimated_usd_nano, r.allocated
  FROM receipts r
  WHERE requested_operation = 'plow:all'
     OR (r.operation = requested_operation AND NOT EXISTS (
         SELECT FROM operation_receipts a WHERE (a.thread_key, a.span_id) = (r.thread_key, r.span_id)))
), span_spend AS (
  SELECT thread_key, span_id, operation, span_start_ms, span_end_ms,
         sum(estimated_usd_nano)::double precision / 1000000000 AS estimated_usd, bool_or(allocated) AS allocated
  FROM spend_rows WHERE span_id IS NOT NULL
  GROUP BY thread_key, span_id, operation, span_start_ms, span_end_ms
), spans AS (
  SELECT coalesce(t.operation, s.operation) AS time_operation, s.operation AS spend_operation,
         coalesce(t.thread_key, s.thread_key) AS thread_key,
         coalesce(t.span_id, s.span_id) AS span_id, coalesce(t.span_start_ms, s.span_start_ms) AS span_start_ms,
         coalesce(t.span_end_ms, s.span_end_ms) AS span_end_ms, t.credited_ms, t.estimated_ms, s.estimated_usd
  FROM contributions t FULL JOIN span_spend s
    ON (t.thread_key, t.span_id) = (s.thread_key, s.span_id)
   AND (t.operation = s.operation OR (t.compound AND t.estimated_ms IS NULL AND NOT s.allocated))
  WHERE coalesce(t.span_id, s.span_id) IS NOT NULL
), selected AS (
  SELECT *, CASE WHEN spend_operation = requested_operation THEN spend_operation ELSE time_operation END AS operation,
         encode(substring(sha256(convert_to(span_id, 'UTF8')) FOR 8), 'hex') AS fingerprint
  FROM spans WHERE (requested_operation) = 'plow:all' OR requested_operation IN (time_operation, spend_operation)
)
SELECT operation AS "Operation", to_timestamp(span_start_ms / 1000.0) AS "Started (UTC)",
       coalesce(CASE WHEN parent.activity_classification = 'wait_group' THEN parent.name END, stages.outline, nullif(detail.tool_input,''), nullif(detail.tool_name,'')) AS "Tool or wait target",
       credited_ms AS "Credited time", span_end_ms - span_start_ms AS "Full duration",
       estimated_usd AS "Estimated API cost",
       operation || ' · ' || to_char(to_timestamp(span_start_ms / 1000.0) AT TIME ZONE 'UTC', 'HH24:MI:SS')
         || CASE WHEN count(*) OVER same_second > 1 THEN ' · ' ||
              row_number() OVER (same_second ORDER BY span_start_ms, selected.thread_key, selected.span_id)
            ELSE '' END AS "Span",
       selected.thread_key AS "_thread", span_start_ms / 1000 * 1000 AS "_from",
       (span_end_ms / 1000 + 1) * 1000 AS "_to", fingerprint AS "_span", 0 AS "_color", estimated_ms AS "Estimated time"
FROM selected
LEFT JOIN plow_read.thread_trace_spans detail ON detail.thread_key = selected.thread_key AND detail.id = selected.span_id
LEFT JOIN plow_read.thread_trace_spans parent ON parent.thread_key = detail.thread_key AND parent.id = detail.parent
LEFT JOIN plow_read.thread_trace_command_stages stages ON stages.thread_key = selected.thread_key AND stages.span_id = selected.span_id
WINDOW same_second AS (PARTITION BY operation, span_start_ms / 1000)
ORDER BY span_start_ms DESC, selected.thread_key, selected.span_id
$$;
