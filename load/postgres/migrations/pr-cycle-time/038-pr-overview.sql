-- Bend2 publishes repository rank, adjacent merge gaps, and non-overlapping
-- attribution bounds. SQL intersects those bounds with independent read models.
CREATE VIEW plow_read.repository_pr_overview AS
SELECT sample.repository, sample.pr_number, rank.rank AS merge_rank,
       rank."startMs" AS scope_start_ms, sample.merged_ms, sample.thread_key,
       rank."openToMergeMs" AS open_to_merge_ms, rank."mergeGapMs" AS merge_gap_ms,
       sample.cutoff_ms, sample.estimated_usd_nano,
       trace.window_start_ms AS trace_start_ms, trace.cutoff_ms AS trace_cutoff_ms,
       spend.window_start_ms AS spend_start_ms, spend.cutoff_ms AS spend_cutoff_ms,
       coalesce(rank."startMs" >= trace.window_start_ms AND sample.merged_ms <= trace.cutoff_ms
         AND NOT (trace.partial OR trace.ci_partial) AND thread.unknown = 0, false) AS complete_time,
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

CREATE FUNCTION plow_read.pr_overview(scope text, preceding text)
RETURNS SETOF plow_read.repository_pr_overview
LANGUAGE sql STABLE SECURITY INVOKER SET jit = off AS $$
    SELECT * FROM plow_read.repository_pr_overview
    WHERE repository = scope
    ORDER BY merge_rank
    LIMIT CASE preceding WHEN '100' THEN 110 WHEN '500' THEN 510 WHEN 'all' THEN NULL ELSE 60 END
$$;

CREATE FUNCTION plow_read.pr_overview_operations(scope text, preceding text, requested_unit text)
RETURNS TABLE (merge_rank bigint, operation text, unit text, amount numeric,
    observations bigint, complete boolean, "from" bigint, "to" bigint, thread_key text)
LANGUAGE sql STABLE SECURITY INVOKER SET jit = off AS $$
    WITH prs AS MATERIALIZED (SELECT * FROM plow_read.pr_overview(scope, preceding))
    SELECT pr.merge_rank, coalesce(t.operation, 'Time without a span'), 'time',
           sum(least(pr.merged_ms, pr.trace_cutoff_ms, t.end_ms) - greatest(pr.scope_start_ms, pr.trace_start_ms, t.start_ms)),
           count(DISTINCT t.span_id), pr.complete_time,
           min(greatest(pr.scope_start_ms, pr.trace_start_ms, t.start_ms)),
           max(least(pr.merged_ms, pr.trace_cutoff_ms, t.end_ms)), pr.thread_key
    FROM prs pr JOIN plow_read.span_operation_time t ON t.thread_key = pr.thread_key
      AND pr.scope_start_ms IS NOT NULL AND pr.trace_cutoff_ms IS NOT NULL
      AND least(pr.merged_ms, pr.trace_cutoff_ms, t.end_ms) > greatest(pr.scope_start_ms, pr.trace_start_ms, t.start_ms)
    WHERE requested_unit = 'time'
    GROUP BY pr.merge_rank, t.operation, pr.complete_time, pr.thread_key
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

-- A complete receipt window does not prove complete attribution to operations.
CREATE FUNCTION plow_read.pr_overview_spend_coverage(scope text, preceding text)
RETURNS TABLE (merge_rank bigint, complete_spend boolean)
LANGUAGE sql STABLE SECURITY INVOKER SET jit = off AS $$
    WITH assigned AS (
        SELECT op.merge_rank, sum(op.amount) AS amount
        FROM plow_read.pr_overview_operations(scope, preceding, 'spend') op
        GROUP BY op.merge_rank
    )
    SELECT pr.merge_rank,
           pr.spend_window_complete AND coalesce(assigned.amount, 0) = pr.estimated_usd_nano
    FROM plow_read.pr_overview(scope, preceding) pr
    LEFT JOIN assigned USING (merge_rank)
$$;

GRANT SELECT ON plow_read.repository_pr_overview TO plow_reader;
GRANT EXECUTE ON FUNCTION plow_read.pr_overview(text, text), plow_read.pr_overview_operations(text, text, text),
  plow_read.pr_overview_spend_coverage(text, text) TO plow_reader;
