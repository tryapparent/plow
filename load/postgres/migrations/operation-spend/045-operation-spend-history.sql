-- The existing writer stores the older receipt slice in the same transaction as
-- the daily report. The live views opt in only to a complete earlier slice.
-- Legacy and partial historical reads retain the daily window.
CREATE VIEW plow_read.operation_spend_publication AS
SELECT CASE WHEN summary->'operationHistory'->'partial' = 'false'::jsonb
              AND summary->'operationHistory'->'cutoffMs' = to_jsonb(window_start_ms)
              AND jsonb_typeof(summary->'operationHistory'->'samples') = 'array'
              AND summary->'operationHistory'->>'windowStartMs' ~ '^[0-9]{1,15}$'
              AND (summary->'operationHistory'->>'windowStartMs')::bigint < window_start_ms
              AND cutoff_ms - (summary->'operationHistory'->>'windowStartMs')::bigint <= 172800000
            THEN (summary->'operationHistory'->>'windowStartMs')::bigint
            ELSE window_start_ms END AS window_start_ms,
       cutoff_ms, partial, unresolved_receipts, pricing_revision, attribution_revision
FROM plow_load.spend;

CREATE VIEW plow_read.operation_spend_receipts AS
SELECT * FROM plow_read.spend_receipts
UNION ALL
SELECT history.cutoff_ms, receipt."sessionId" AS session_id, receipt."timestampMs" AS timestamp_ms,
       receipt."eventId" AS event_id, receipt.status, receipt."estimatedUsdNano" AS estimated_usd_nano,
       receipt."usageGap" AS usage_gap, receipt.activity, receipt."activityStatus" AS activity_status,
       receipt.reference, receipt."activityReference" AS activity_reference,
       receipt."sourceAction" AS source_action
FROM plow_load.spend snapshot
JOIN plow_read.operation_spend_publication history USING (cutoff_ms)
CROSS JOIN LATERAL jsonb_to_recordset(CASE WHEN history.window_start_ms < snapshot.window_start_ms
                             THEN snapshot.summary->'operationHistory'->'samples' ELSE '[]'::jsonb END) AS receipt(
    "sessionId" text, "timestampMs" bigint, "eventId" text, status text, "estimatedUsdNano" bigint,
    "usageGap" boolean, activity text, "activityStatus" text, reference jsonb, "activityReference" jsonb,
    "sourceAction" jsonb
)
WHERE history.window_start_ms < snapshot.window_start_ms
  AND receipt."timestampMs" >= history.window_start_ms AND receipt."timestampMs" < snapshot.window_start_ms;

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

CREATE OR REPLACE VIEW plow_read.span_operation_spend AS
WITH priced AS (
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
OFFSET 0;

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
WHERE run.source = 't3_history' AND run.id LIKE 'run:%' AND run.parent = '';

-- Intersect Bend2's prepared timing gap bounds with its exclusive delivery bounds.
-- Exact landed CI can also contribute after merge. Gap windows and reason counts
-- are published separately, so a GitHub gap keeps later windows conservative.
CREATE OR REPLACE VIEW plow_read.repository_pr_overview AS
SELECT sample.repository, sample.pr_number, rank.rank AS merge_rank,
       rank."startMs" AS scope_start_ms, sample.merged_ms, sample.thread_key,
       rank."openToMergeMs" AS open_to_merge_ms, rank."mergeGapMs" AS merge_gap_ms,
       sample.cutoff_ms, sample.estimated_usd_nano,
       trace.window_start_ms AS trace_start_ms, trace.cutoff_ms AS trace_cutoff_ms,
       spend.window_start_ms AS spend_start_ms, spend.cutoff_ms AS spend_cutoff_ms,
       coalesce(rank."startMs" >= trace.window_start_ms AND sample.merged_ms <= trace.cutoff_ms
         AND NOT (trace.partial OR trace.ci_partial)
         AND (thread.unknown = 0 OR (
           thread.timing_gap_windows IS NOT NULL AND thread.timing_gaps IS NOT NULL
           AND NOT EXISTS (
             SELECT FROM jsonb_to_recordset(thread.timing_gap_windows) AS gap("fromMs" bigint, "toMs" bigint)
             WHERE (gap."toMs" = 0 OR gap."toMs" > rank."startMs")
               AND (gap."fromMs" = 0 OR gap."fromMs" < sample.merged_ms
                 OR EXISTS (
                   SELECT FROM jsonb_to_recordset(thread.timing_gaps) AS reasons(reason text)
                   WHERE starts_with(reasons.reason, 'github_actions_')
                 ))
           )
         )), false) AS complete_time,
       coalesce(rank."startMs" >= spend.window_start_ms AND sample.merged_ms <= spend.cutoff_ms
         AND rank."startMs" >= trace.window_start_ms AND sample.merged_ms <= trace.cutoff_ms
         AND NOT (spend.partial OR trace.partial) AND sample.spend_status = 'measured'
         AND thread.thread_key IS NOT NULL AND sample.started_ms = rank."startMs", false) AS spend_window_complete
FROM plow_load.pr_cycle_time snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.delivery_cycle->'overviewSamples') AS rank(
    repository text, "prNumber" text, rank bigint, "startMs" bigint, "openToMergeMs" bigint, "mergeGapMs" bigint
)
JOIN plow_read.repository_pr_cycle_samples sample
  ON sample.repository = rank.repository AND sample.pr_number = rank."prNumber"
LEFT JOIN plow_read.thread_trace_publication trace ON true
LEFT JOIN plow_read.operation_spend_publication spend ON true
LEFT JOIN plow_read.thread_trace_threads thread ON thread.thread_key = sample.thread_key;

GRANT SELECT ON plow_read.operation_spend_publication, plow_read.operation_spend_receipts TO plow_reader;
