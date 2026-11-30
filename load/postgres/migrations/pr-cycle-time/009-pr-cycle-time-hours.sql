CREATE OR REPLACE VIEW plow_read.pr_cycle_time AS
SELECT to_timestamp(day."dayMs" / 1000.0) AS day_utc,
       day."mergedCount" AS merged_count,
       day."p50Ms" AS p50_ms, day."p90Ms" AS p90_ms, day."p95Ms" AS p95_ms,
       snapshot.partial,
       to_timestamp(snapshot.cutoff_ms / 1000.0) AS cutoff,
       day.hours
FROM plow_load.pr_cycle_time snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.days) AS day(
    "dayMs" bigint, "mergedCount" bigint, "p50Ms" bigint, "p90Ms" bigint, "p95Ms" bigint, hours jsonb
);
