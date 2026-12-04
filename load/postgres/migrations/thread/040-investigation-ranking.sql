ALTER TABLE plow_load.thread_critical_path ADD COLUMN investigation text;

CREATE OR REPLACE VIEW plow_read.thread_critical_path AS
SELECT thread_key, classification, start_ms, end_ms, span_id, operation, estimated, investigation
FROM plow_load.thread_critical_path;

CREATE OR REPLACE VIEW plow_read.span_operation_time AS
SELECT path.thread_key, span.id AS span_id, coalesce(path.operation, span.name) AS operation,
       path.start_ms, path.end_ms, span.start_ms AS span_start_ms, span.end_ms AS span_end_ms,
       path.estimated, path.investigation, path.classification
FROM plow_read.thread_critical_path path
LEFT JOIN plow_read.thread_trace_spans span ON span.thread_key = path.thread_key AND span.id = path.span_id
WHERE path.classification NOT IN ('human_wait', 'scheduled_wait');

ALTER FUNCTION plow_load.publish_thread_traces(jsonb) RENAME TO store_trace_before_investigation;
REVOKE EXECUTE ON FUNCTION plow_load.store_trace_before_investigation(jsonb) FROM plow_writer;

CREATE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, plow_load SET temp_file_limit = '256MB' AS $$
DECLARE
    receipt jsonb;
BEGIN
    receipt := plow_load.store_trace_before_investigation(batch);
    IF (receipt->>'cutoffMs')::bigint IS DISTINCT FROM (batch->>'cutoffMs')::bigint THEN
        RETURN receipt;
    END IF;

    WITH named AS MATERIALIZED (
        SELECT thread->>'threadKey' AS thread_key, section.start AS start_ms, section."spanId" AS span_id,
               nullif(section.investigation, '') AS investigation
        FROM jsonb_array_elements(batch->'threads') AS thread
        CROSS JOIN LATERAL jsonb_to_recordset(thread->'criticalPath') AS section(start bigint, "spanId" text, investigation text)
        WHERE section.investigation <> ''
    )
    UPDATE plow_load.thread_critical_path AS path
    SET investigation = named.investigation
    FROM named
    WHERE (path.thread_key, path.start_ms, path.span_id) = (named.thread_key, named.start_ms, named.span_id)
      AND path.investigation IS DISTINCT FROM named.investigation;
    RETURN receipt;
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_thread_traces(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_thread_traces(jsonb) TO plow_writer;

CREATE OR REPLACE FUNCTION plow_read.pr_overview_operations(scope text, preceding text, requested_unit text)
RETURNS TABLE (merge_rank bigint, operation text, unit text, amount numeric,
    observations bigint, complete boolean, "from" bigint, "to" bigint, thread_key text)
LANGUAGE sql STABLE SECURITY INVOKER SET jit = off AS $$
    WITH prs AS MATERIALIZED (SELECT * FROM plow_read.pr_overview(scope, preceding))
    SELECT pr.merge_rank,
           CASE WHEN requested_unit = 'investigation_missing' THEN t.classification
                WHEN requested_unit IN ('investigation', 'investigation_estimated') THEN t.investigation
                ELSE coalesce(t.operation, 'Time without a span') END AS operation,
           requested_unit,
           sum(least(pr.merged_ms, pr.trace_cutoff_ms, t.end_ms) - greatest(pr.scope_start_ms, pr.trace_start_ms, t.start_ms)),
           count(DISTINCT t.span_id), pr.complete_time,
           min(greatest(pr.scope_start_ms, pr.trace_start_ms, t.start_ms)),
           max(least(pr.merged_ms, pr.trace_cutoff_ms, t.end_ms)), pr.thread_key
    FROM prs pr JOIN plow_read.span_operation_time t ON t.thread_key = pr.thread_key
      AND pr.scope_start_ms IS NOT NULL AND pr.trace_cutoff_ms IS NOT NULL
      AND least(pr.merged_ms, pr.trace_cutoff_ms, t.end_ms) > greatest(pr.scope_start_ms, pr.trace_start_ms, t.start_ms)
    WHERE CASE requested_unit
        WHEN 'time' THEN true
        WHEN 'estimated_time' THEN t.estimated
        WHEN 'investigation' THEN t.investigation IS NOT NULL
        WHEN 'investigation_estimated' THEN t.investigation IS NOT NULL AND t.estimated
        WHEN 'investigation_missing' THEN t.investigation IS NULL
        ELSE false
      END
    GROUP BY pr.merge_rank, 2, pr.complete_time, pr.thread_key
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
