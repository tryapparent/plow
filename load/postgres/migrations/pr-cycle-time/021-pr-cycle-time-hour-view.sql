CREATE VIEW plow_read.pr_cycle_time_by_hour AS
SELECT to_timestamp(hour."hourMs" / 1000.0) AS hour_utc,
       hour."mergedCount" AS merged_count, hour."sampleCount" AS sample_count,
       hour."p50Ms" AS p50_ms, hour."p90Ms" AS p90_ms, hour."p99Ms" AS p99_ms,
       daily.partial, daily.cutoff
FROM plow_read.pr_cycle_time daily
CROSS JOIN LATERAL jsonb_to_recordset(NULLIF(daily.hours, 'null'::jsonb)) AS hour(
    "hourMs" bigint, "mergedCount" bigint, "sampleCount" bigint, "p50Ms" bigint, "p90Ms" bigint, "p99Ms" bigint
);

GRANT SELECT ON plow_read.pr_cycle_time_by_hour TO plow_reader;
