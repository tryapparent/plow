CREATE OR REPLACE FUNCTION plow_read.pr_overview_operations(scope text, preceding text, requested_unit text)
RETURNS TABLE (merge_rank bigint, operation text, unit text, amount numeric,
    observations bigint, complete boolean, "from" bigint, "to" bigint, thread_key text)
LANGUAGE sql STABLE SECURITY INVOKER SET jit = off AS $$
    WITH prs AS MATERIALIZED (SELECT * FROM plow_read.pr_overview(scope, preceding))
    SELECT pr.merge_rank, coalesce(t.operation, 'Time without a span'), requested_unit,
           sum(least(pr.merged_ms, pr.trace_cutoff_ms, t.end_ms) - greatest(pr.scope_start_ms, pr.trace_start_ms, t.start_ms)),
           count(DISTINCT t.span_id), pr.complete_time,
           min(greatest(pr.scope_start_ms, pr.trace_start_ms, t.start_ms)),
           max(least(pr.merged_ms, pr.trace_cutoff_ms, t.end_ms)), pr.thread_key
    FROM prs pr JOIN plow_read.span_operation_time t ON t.thread_key = pr.thread_key
      AND pr.scope_start_ms IS NOT NULL AND pr.trace_cutoff_ms IS NOT NULL
      AND least(pr.merged_ms, pr.trace_cutoff_ms, t.end_ms) > greatest(pr.scope_start_ms, pr.trace_start_ms, t.start_ms)
    WHERE requested_unit IN ('time', 'estimated_time')
      AND (requested_unit = 'time' OR t.estimated)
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
