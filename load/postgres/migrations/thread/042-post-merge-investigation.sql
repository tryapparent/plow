CREATE VIEW plow_read.pr_merge_identity AS
SELECT p.repository, p."prNumber", p."threadKey", p."mergedMs", p."mergeSha"
FROM plow_load.pr_cycle_time snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.delivery_cycle->'samples') AS p(
    repository text, "prNumber" text, "threadKey" text, "mergedMs" bigint, "mergeSha" text
)
WHERE p."mergeSha" ~ '^[0-9a-f]{40}$';

GRANT SELECT ON plow_read.pr_merge_identity TO plow_reader;

CREATE OR REPLACE FUNCTION plow_read.pr_overview_operations(scope text, preceding text, requested_unit text)
RETURNS TABLE (merge_rank bigint, operation text, unit text, amount numeric,
    observations bigint, complete boolean, "from" bigint, "to" bigint, thread_key text)
LANGUAGE sql STABLE SECURITY INVOKER SET jit = off AS $$
    WITH prs AS MATERIALIZED (SELECT * FROM plow_read.pr_overview(scope, preceding)),
    -- The prepared sample carries Bend2's reconciled merge SHA. Match the
    -- published CI attempt identity before clipping against the PR cohort.
    exact_merges AS MATERIALIZED (
        SELECT p."threadKey" AS thread_key, p."mergeSha" AS sha,
               min(p."prNumber") AS pr_number, min(p."mergedMs") AS merged_ms
        FROM plow_read.pr_merge_identity p
        WHERE p.repository = scope AND p."mergeSha" ~ '^[0-9a-f]{40}$'
          AND p."threadKey" IS NOT NULL AND p."mergedMs" IS NOT NULL
          AND requested_unit IN ('investigation', 'investigation_estimated', 'investigation_missing')
        GROUP BY 1,2
        HAVING count(*) = 1
    ), clipped AS (
        SELECT pr.merge_rank, pr.complete_time, pr.thread_key, t.span_id, t.investigation,
               t.classification, t.operation, t.estimated,
               greatest(pr.trace_start_ms, t.start_ms,
                   CASE WHEN landed.pr_number IS NULL THEN pr.scope_start_ms ELSE pr.merged_ms END) AS from_ms,
               least(pr.trace_cutoff_ms, t.end_ms,
                   CASE WHEN landed.pr_number IS NULL THEN pr.merged_ms ELSE pr.trace_cutoff_ms END) AS to_ms
        FROM prs pr JOIN plow_read.span_operation_time t ON t.thread_key = pr.thread_key
        LEFT JOIN exact_merges landed ON landed.thread_key = t.thread_key
          AND t.classification IN ('ci_execution', 'ci_queue')
          AND starts_with(regexp_replace(t.span_id, '^queue:', ''), 'ci:' || length(scope)::text || ':' || scope)
          AND landed.sha = right(split_part(t.span_id, '/job/', 1), 40)
          AND t.start_ms >= landed.merged_ms
        WHERE pr.trace_cutoff_ms IS NOT NULL
          AND (landed.pr_number = pr.pr_number OR (landed.pr_number IS NULL AND pr.scope_start_ms IS NOT NULL))
    )
    SELECT t.merge_rank,
           CASE WHEN requested_unit = 'investigation_missing' THEN t.classification
                WHEN requested_unit IN ('investigation', 'investigation_estimated') THEN t.investigation
                ELSE coalesce(t.operation, 'Time without a span') END AS operation,
           requested_unit, sum(t.to_ms - t.from_ms), count(DISTINCT t.span_id), t.complete_time,
           min(t.from_ms), max(t.to_ms), t.thread_key
    FROM clipped t
    WHERE t.to_ms > t.from_ms AND CASE requested_unit
        WHEN 'time' THEN true
        WHEN 'estimated_time' THEN t.estimated
        WHEN 'investigation' THEN t.investigation IS NOT NULL
        WHEN 'investigation_estimated' THEN t.investigation IS NOT NULL AND t.estimated
        WHEN 'investigation_missing' THEN t.investigation IS NULL
        ELSE false
      END
    GROUP BY t.merge_rank, 2, t.complete_time, t.thread_key
    UNION ALL
    SELECT pr.merge_rank, s.operation, 'spend',
           sum(s.estimated_usd_nano), count(*), pr.spend_window_complete,
           min(s.timestamp_ms), max(s.timestamp_ms + 1), pr.thread_key
    FROM prs pr JOIN plow_read.span_operation_spend s ON s.thread_key = pr.thread_key
      AND pr.scope_start_ms IS NOT NULL AND pr.spend_cutoff_ms IS NOT NULL AND s.operation IS NOT NULL
      AND s.timestamp_ms >= greatest(pr.scope_start_ms, pr.spend_start_ms)
      AND s.timestamp_ms < least(pr.merged_ms, pr.spend_cutoff_ms)
    WHERE requested_unit = 'spend'
    GROUP BY pr.merge_rank, s.operation, pr.spend_window_complete, pr.thread_key
$$;
