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
       sample."sequentialSpendCoverage" AS sequential_spend_coverage
FROM plow_load.pr_cycle_time snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.delivery_cycle->'samples') AS sample(
    repository text, "prNumber" text, "openedMs" bigint, "startedMs" bigint, "mergedMs" bigint,
    "threadKey" text, "elapsedMs" bigint, "humanWaitMs" bigint, "adjustedElapsedMs" bigint, status text,
    "estimatedUsdNano" bigint, "pricedRequests" integer, "unpricedRequests" integer, "spendStatus" text, "beforeOpenAdjustedMs" bigint, "afterOpenAdjustedMs" bigint,
    "observedBeforeOpenUsdNano" bigint, "observedAfterOpenUsdNano" bigint, "observedTotalUsdNano" bigint,
    "sequentialSpendUsdNano" bigint, "sequentialSpendCoverage" text
);
