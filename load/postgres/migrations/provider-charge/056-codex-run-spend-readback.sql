-- Keep existing publications and root IDs readable while admitting native Codex runs.
CREATE INDEX thread_trace_agent_run_roots
ON plow_load.thread_trace_spans (thread_key, start_ms)
WHERE source IN ('t3_history', 'codex_history') AND id LIKE 'run:%' AND parent = '';

DROP INDEX plow_load.thread_trace_run_roots;

CREATE OR REPLACE VIEW plow_read.thread_run_spend_receipts AS
WITH receipts AS (
    SELECT DISTINCT session_id, event_id, timestamp_ms, status, estimated_usd_nano,
           usage_gap, reference, source_action
    FROM plow_read.operation_spend_receipts
    WHERE session_id <> '' AND event_id <> ''
), claims AS (
    SELECT *, count(*) OVER (PARTITION BY session_id, event_id) AS variants
    FROM receipts
), matched_calls AS MATERIALIZED (
    SELECT claim.*, call.thread_key, call.parent, call.start_ms, call.end_ms
    FROM claims claim
    JOIN plow_read.thread_trace_spans call
      ON call.source = 'codex_history'
     AND call.evidence_id = claim.source_action->>'invocationId'
     AND call.id = 'codex:' || length(claim.session_id) || ':' || claim.session_id || (claim.source_action->>'invocationId')
     AND claim.source_action#>>'{reference,plowSource}' = 'codex_history'
     AND call.start_ms = CASE
           WHEN claim.source_action#>>'{reference,timestampNs}' ~ '^[0-9]{7,19}$'
           THEN div((claim.source_action#>>'{reference,timestampNs}')::numeric, 1000000)::bigint
         END
    CROSS JOIN plow_read.thread_trace_publication trace
    CROSS JOIN plow_read.operation_spend_publication spend
    WHERE claim.status IS DISTINCT FROM 'repeated'
      AND call.start_ms >= greatest(trace.window_start_ms, spend.window_start_ms)
      AND call.end_ms <= least(trace.cutoff_ms, spend.cutoff_ms)
      AND claim.timestamp_ms < least(trace.cutoff_ms, spend.cutoff_ms)
), candidates AS (
    SELECT call.*, run.id AS run_key,
           coalesce(wait_group.parent, wait_phase.parent, call.parent) = run.id AS exact_parent
    FROM matched_calls call
    LEFT JOIN plow_read.thread_trace_spans wait_phase
      ON wait_phase.thread_key = call.thread_key
     AND wait_phase.id = call.parent
     AND wait_phase.source = 'transform'
     AND wait_phase.activity_classification = 'wait_group'
    LEFT JOIN plow_read.thread_trace_spans wait_group
      ON wait_group.thread_key = call.thread_key
     AND wait_group.id = wait_phase.parent
     AND wait_group.source = 'transform'
     AND wait_group.activity_classification = 'wait_group'
    JOIN plow_read.thread_trace_spans run
      ON run.thread_key = call.thread_key
     AND run.source IN ('t3_history', 'codex_history') AND run.id LIKE 'run:%' AND run.parent = ''
     AND coalesce(wait_group.parent, wait_phase.parent, call.parent) IN ('', run.id)
     AND call.start_ms >= run.start_ms AND call.end_ms <= run.end_ms
     AND call.timestamp_ms BETWEEN call.start_ms AND run.end_ms
), resolved AS (
    SELECT *, count(*) OVER (PARTITION BY session_id, event_id) AS owners
    FROM candidates
), scoped AS (
    SELECT DISTINCT ON (thread_key, run_key, session_id, event_id) *,
           variants <> 1 OR owners <> 1 OR NOT exact_parent AS ambiguous
    FROM resolved
    ORDER BY thread_key, run_key, session_id, event_id, timestamp_ms
)
SELECT thread_key, run_key, session_id, event_id, CASE WHEN NOT ambiguous THEN timestamp_ms END AS timestamp_ms,
       CASE WHEN ambiguous THEN 'ambiguous' ELSE status END AS status,
       CASE WHEN NOT ambiguous AND status = 'estimated' THEN estimated_usd_nano END AS estimated_usd_nano,
       CASE WHEN NOT ambiguous THEN usage_gap END AS usage_gap,
       CASE WHEN NOT ambiguous THEN reference END AS reference,
       CASE WHEN NOT ambiguous THEN source_action END AS source_action
FROM scoped;

CREATE OR REPLACE VIEW plow_read.thread_run_spend AS
WITH subtotals AS (
    SELECT thread_key, run_key, sum(estimated_usd_nano) AS estimated_usd_nano,
           count(estimated_usd_nano) AS priced_requests,
           count(*) FILTER (WHERE estimated_usd_nano IS NULL AND status IS DISTINCT FROM 'ambiguous') AS unpriced_requests,
           count(*) FILTER (WHERE status = 'ambiguous') AS ambiguous_receipts
    FROM plow_read.thread_run_spend_receipts
    GROUP BY thread_key, run_key
)
SELECT run.thread_key, run.id AS run_key, run.start_ms AS run_start_ms, run.end_ms AS run_end_ms,
       trace.cutoff_ms AS trace_cutoff_ms, spend.cutoff_ms AS spend_cutoff_ms,
       trace.window_start_ms AS trace_window_start_ms, spend.window_start_ms AS spend_window_start_ms,
       CASE WHEN spend.cutoff_ms IS NOT NULL AND coverage.start_ms < coverage.end_ms
            THEN coverage.start_ms END AS coverage_start_ms,
       CASE WHEN spend.cutoff_ms IS NOT NULL AND coverage.start_ms < coverage.end_ms
            THEN coverage.end_ms END AS coverage_end_ms,
       trace.partial AS trace_partial, spend.partial AS spend_partial,
       spend.pricing_revision, spend.attribution_revision, spend.unresolved_receipts,
       subtotals.estimated_usd_nano, coalesce(subtotals.priced_requests, 0) AS priced_requests,
       coalesce(subtotals.unpriced_requests, 0) AS unpriced_requests,
       coalesce(subtotals.ambiguous_receipts, 0) AS ambiguous_receipts
FROM plow_read.thread_trace_spans run
CROSS JOIN plow_read.thread_trace_publication trace
LEFT JOIN plow_read.operation_spend_publication spend ON true
CROSS JOIN LATERAL (
    SELECT greatest(trace.window_start_ms, spend.window_start_ms, run.start_ms) AS start_ms,
           least(trace.cutoff_ms, spend.cutoff_ms, run.end_ms) AS end_ms
) coverage
LEFT JOIN subtotals ON subtotals.thread_key = run.thread_key AND subtotals.run_key = run.id
WHERE run.source IN ('t3_history', 'codex_history') AND run.id LIKE 'run:%' AND run.parent = '';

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
  WHERE thread_key = requested_thread AND id = split_part(requested_run, '|', 2) AND id LIKE 'run:%'
    AND parent = '' AND source IN ('t3_history', 'codex_history')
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
