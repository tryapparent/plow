CREATE VIEW plow_read.thread_run_spend_receipts AS
WITH receipts AS (
    SELECT DISTINCT session_id, event_id, timestamp_ms, status, estimated_usd_nano,
           usage_gap, reference, source_action
    FROM plow_read.spend_receipts
    WHERE session_id <> '' AND event_id <> ''
), claims AS (
    SELECT *, count(*) OVER (PARTITION BY session_id, event_id) AS variants
    FROM receipts
), candidates AS (
    SELECT run.thread_key, run.id AS run_key, claim.*, call.parent = run.id AS exact_parent
    FROM claims claim
    JOIN plow_read.thread_trace_spans call
      ON call.source = 'codex_history'
     AND call.evidence_id = claim.source_action->>'invocationId'
     AND call.id = 'codex:' || length(claim.session_id) || ':' || claim.session_id || call.evidence_id
     AND claim.source_action#>>'{reference,plowSource}' = 'codex_history'
     AND call.start_ms = CASE
           WHEN claim.source_action#>>'{reference,timestampNs}' ~ '^[0-9]{7,19}$'
           THEN div((claim.source_action#>>'{reference,timestampNs}')::numeric, 1000000)
         END
    JOIN plow_read.thread_trace_spans run
      ON run.thread_key = call.thread_key
     AND run.source = 't3_history' AND run.id LIKE 'run:%' AND run.parent = ''
     AND call.parent IN ('', run.id)
     AND call.start_ms >= run.start_ms AND call.end_ms <= run.end_ms
     AND claim.timestamp_ms BETWEEN call.start_ms AND run.end_ms
    CROSS JOIN plow_read.thread_trace_publication trace
    CROSS JOIN plow_read.spend_latest spend
    WHERE claim.status IS DISTINCT FROM 'repeated'
      AND call.start_ms >= greatest(trace.window_start_ms, spend.window_start_ms)
      AND call.end_ms <= least(trace.cutoff_ms, spend.cutoff_ms)
      AND claim.timestamp_ms < least(trace.cutoff_ms, spend.cutoff_ms)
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

CREATE VIEW plow_read.thread_run_spend AS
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
LEFT JOIN plow_read.spend_latest spend ON true
CROSS JOIN LATERAL (
    SELECT greatest(trace.window_start_ms, spend.window_start_ms, run.start_ms) AS start_ms,
           least(trace.cutoff_ms, spend.cutoff_ms, run.end_ms) AS end_ms
) coverage
LEFT JOIN subtotals ON subtotals.thread_key = run.thread_key AND subtotals.run_key = run.id
WHERE run.source = 't3_history' AND run.id LIKE 'run:%' AND run.parent = '';

GRANT SELECT ON plow_read.thread_run_spend, plow_read.thread_run_spend_receipts TO plow_reader;
