CREATE OR REPLACE VIEW plow_read.repository_pr_cycle_samples AS
SELECT sample.repository, sample."prNumber" AS pr_number, sample."openedMs" AS opened_ms,
       sample."startedMs" AS started_ms, sample."mergedMs" AS merged_ms, sample."threadKey" AS thread_key,
       sample."elapsedMs" AS elapsed_ms, sample."humanWaitMs" AS human_wait_ms,
       sample."adjustedElapsedMs" AS adjusted_elapsed_ms, sample.status,
       snapshot.cutoff_ms, snapshot.published_at, sample."estimatedUsdNano" AS estimated_usd_nano,
       sample."pricedRequests" AS priced_requests, sample."unpricedRequests" AS unpriced_requests,
       sample."spendStatus" AS spend_status,
       sample."beforeOpenAdjustedMs" AS before_open_adjusted_ms,
       sample."afterOpenAdjustedMs" AS after_open_adjusted_ms,
       sample."observedBeforeOpenUsdNano" AS observed_before_open_usd_nano,
       sample."observedAfterOpenUsdNano" AS observed_after_open_usd_nano,
       sample."observedTotalUsdNano" AS observed_total_usd_nano,
       sample."sequentialSpendUsdNano" AS sequential_spend_usd_nano,
       sample."sequentialSpendCoverage" AS sequential_spend_coverage,
       sample."sequentialPricedRequests" AS sequential_priced_requests
FROM plow_load.pr_cycle_time snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.delivery_cycle->'samples') AS sample(
    repository text, "prNumber" text, "openedMs" bigint, "startedMs" bigint, "mergedMs" bigint,
    "threadKey" text, "elapsedMs" bigint, "humanWaitMs" bigint, "adjustedElapsedMs" bigint, status text,
    "estimatedUsdNano" bigint, "pricedRequests" integer, "unpricedRequests" integer, "spendStatus" text, "beforeOpenAdjustedMs" bigint, "afterOpenAdjustedMs" bigint,
    "observedBeforeOpenUsdNano" bigint, "observedAfterOpenUsdNano" bigint, "observedTotalUsdNano" bigint,
    "sequentialSpendUsdNano" bigint, "sequentialSpendCoverage" text, "sequentialPricedRequests" bigint
);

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
         AND NOT (spend.partial OR trace.partial) AND thread.thread_key IS NOT NULL
         AND (sample.spend_status = 'measured' AND sample.started_ms = rank."startMs"
           OR sample.sequential_spend_coverage = 'sequential-estimate' AND sample.sequential_priced_requests > 0
             AND sample.sequential_spend_usd_nano IS NOT NULL),
         false) AS spend_window_complete,
       CASE WHEN sample.sequential_spend_coverage = 'sequential-estimate' AND sample.sequential_priced_requests > 0
            THEN sample.sequential_spend_usd_nano ELSE sample.estimated_usd_nano END AS operation_spend_target_nano,
       CASE WHEN sample.sequential_spend_coverage = 'sequential-estimate'
            THEN sample.sequential_priced_requests END AS operation_spend_target_receipts
FROM plow_load.pr_cycle_time snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.delivery_cycle->'overviewSamples') AS rank(
    repository text, "prNumber" text, rank bigint, "startMs" bigint, "openToMergeMs" bigint, "mergeGapMs" bigint
)
JOIN plow_read.repository_pr_cycle_samples sample
  ON sample.repository = rank.repository AND sample.pr_number = rank."prNumber"
LEFT JOIN plow_read.thread_trace_publication trace ON true
LEFT JOIN plow_read.operation_spend_publication spend ON true
LEFT JOIN plow_read.thread_trace_threads thread ON thread.thread_key = sample.thread_key;

-- Compare against Bend2's independently priced exclusive window. Keep scope
-- coverage separate from full-thread causal PR spend in the cycle-time view.
CREATE OR REPLACE FUNCTION plow_read.pr_overview_spend_coverage(scope text, preceding text)
RETURNS TABLE (merge_rank bigint, complete_spend boolean)
LANGUAGE sql STABLE SECURITY INVOKER SET jit = off AS $$
    WITH prs AS MATERIALIZED (SELECT * FROM plow_read.pr_overview(scope, preceding)), assigned AS (
        SELECT pr.merge_rank, sum(receipt.estimated_usd_nano) AS amount,
               count(DISTINCT (receipt.session_id, receipt.event_id, receipt.timestamp_ms)) AS receipts
        FROM prs pr JOIN plow_read.span_operation_spend_allocated receipt ON receipt.thread_key = pr.thread_key
          AND receipt.timestamp_ms >= pr.scope_start_ms AND receipt.timestamp_ms < pr.merged_ms
        WHERE pr.spend_window_complete AND receipt.operation IS NOT NULL AND receipt.estimated_usd_nano > 0
        GROUP BY pr.merge_rank
    )
    SELECT pr.merge_rank, pr.spend_window_complete
      AND coalesce(assigned.amount, 0) = pr.operation_spend_target_nano
      AND (pr.operation_spend_target_receipts IS NULL OR coalesce(assigned.receipts, 0) = pr.operation_spend_target_receipts)
    FROM prs pr LEFT JOIN assigned USING (merge_rank)
$$;
