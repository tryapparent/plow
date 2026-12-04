-- Published trace JSON already stores direct polls, wait groups and optional wait phases.
-- Resolve those existing PostgreSQL parents at read time so retained publications work
-- before the next native trace roll. Keep the receipt clock, bounds and uniqueness checks.
CREATE OR REPLACE VIEW plow_read.thread_run_spend_receipts AS
WITH receipts AS (
    SELECT DISTINCT session_id, event_id, timestamp_ms, status, estimated_usd_nano,
           usage_gap, reference, source_action
    FROM plow_read.spend_receipts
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
    CROSS JOIN plow_read.spend_latest spend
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
     AND run.source = 't3_history' AND run.id LIKE 'run:%' AND run.parent = ''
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
