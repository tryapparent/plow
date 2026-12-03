ALTER TABLE plow_load.pr_cycle_time
    ADD COLUMN delivery_cycle jsonb,
    ADD COLUMN published_at timestamptz;

CREATE OR REPLACE FUNCTION plow_load.publish_pr_cycle_time(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    stored plow_load.pr_cycle_time;
    input_cutoff bigint := (batch->>'cutoffMs')::bigint;
    input_partial boolean := (batch->>'partial')::boolean;
    input_delivery jsonb := NULLIF(batch->'deliveryCycle', 'null') - 'usageSessions';
BEGIN
    INSERT INTO plow_load.pr_cycle_time AS publication (cutoff_ms, partial, days, delivery_cycle, published_at)
    VALUES (input_cutoff, input_partial, batch->'days', input_delivery, clock_timestamp())
    ON CONFLICT (singleton) DO UPDATE SET cutoff_ms = excluded.cutoff_ms, partial = excluded.partial,
        days = excluded.days, delivery_cycle = excluded.delivery_cycle, published_at = excluded.published_at
    WHERE publication.cutoff_ms < excluded.cutoff_ms;

    SELECT * INTO STRICT stored FROM plow_load.pr_cycle_time;
    IF stored.cutoff_ms = input_cutoff
       AND (stored.partial IS DISTINCT FROM input_partial OR stored.days IS DISTINCT FROM batch->'days'
            OR stored.delivery_cycle IS DISTINCT FROM input_delivery) THEN
        RAISE EXCEPTION USING ERRCODE = '23505', MESSAGE = 'PR cycle time payload conflicts at the same cutoff';
    END IF;

    RETURN jsonb_build_object('cutoffMs', input_cutoff);
END
$$;

CREATE VIEW plow_read.repository_pr_cycle_time AS
SELECT comparison->>'repository' AS repository, period.period,
       period."windowStartMs" AS window_start_ms, period."windowEndMs" AS window_end_ms,
       period."mergedCount" AS merged_count, period."timedCount" AS timed_count,
       period."averageElapsedMs" AS average_elapsed_ms, period."unlinkedCount" AS unlinked_count,
       period."ambiguousCount" AS ambiguous_count, period."missingStartCount" AS missing_start_count,
       comparison->>'comparisonStatus' AS comparison_status, comparison->>'direction' AS direction,
       snapshot.cutoff_ms, snapshot.published_at,
       snapshot.delivery_cycle->>'revision' AS comparison_revision,
       (snapshot.delivery_cycle->>'threadWindowStartMs')::bigint AS thread_window_start_ms,
       (snapshot.delivery_cycle->>'threadPartial')::boolean AS thread_partial,
       period."pricedCount" AS priced_count, period."averageUsdNano" AS average_usd_nano,
       comparison->>'spendComparisonStatus' AS spend_comparison_status, comparison->>'spendDirection' AS spend_direction,
       (snapshot.delivery_cycle->>'usageWindowStartMs')::bigint AS usage_window_start_ms,
       (snapshot.delivery_cycle->>'usagePartial')::boolean AS usage_partial
FROM plow_load.pr_cycle_time snapshot
CROSS JOIN LATERAL jsonb_array_elements(snapshot.delivery_cycle->'comparisons') AS comparisons(comparison)
CROSS JOIN LATERAL (VALUES (comparison->'baseline'),(comparison->'recent')) AS periods(value)
CROSS JOIN LATERAL jsonb_to_record(periods.value) AS period(
    period text, "windowStartMs" bigint, "windowEndMs" bigint, "mergedCount" integer,
    "timedCount" integer, "averageElapsedMs" bigint, "unlinkedCount" integer, "ambiguousCount" integer,
    "missingStartCount" integer, "pricedCount" integer, "averageUsdNano" bigint
);

CREATE VIEW plow_read.repository_pr_cycle_samples AS
SELECT sample.repository, sample."prNumber" AS pr_number, sample."openedMs" AS opened_ms,
       sample."startedMs" AS started_ms, sample."mergedMs" AS merged_ms, sample."threadKey" AS thread_key,
       sample."elapsedMs" AS elapsed_ms, sample."humanWaitMs" AS human_wait_ms,
       sample."adjustedElapsedMs" AS adjusted_elapsed_ms, sample.status,
       snapshot.cutoff_ms, snapshot.published_at, sample."estimatedUsdNano" AS estimated_usd_nano,
       sample."pricedRequests" AS priced_requests, sample."unpricedRequests" AS unpriced_requests,
       sample."spendStatus" AS spend_status
FROM plow_load.pr_cycle_time snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.delivery_cycle->'samples') AS sample(
    repository text, "prNumber" text, "openedMs" bigint, "startedMs" bigint, "mergedMs" bigint,
    "threadKey" text, "elapsedMs" bigint, "humanWaitMs" bigint, "adjustedElapsedMs" bigint, status text,
    "estimatedUsdNano" bigint, "pricedRequests" integer, "unpricedRequests" integer, "spendStatus" text
);

GRANT SELECT ON plow_read.repository_pr_cycle_time, plow_read.repository_pr_cycle_samples TO plow_reader;
