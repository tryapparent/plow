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
LEFT JOIN plow_read.spend_latest spend ON true
LEFT JOIN plow_read.thread_trace_threads thread ON thread.thread_key = sample.thread_key;
