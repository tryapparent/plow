CREATE TABLE plow_load.thread_trace_spend_parts (
    thread_key text NOT NULL,
    span_id text NOT NULL,
    from_part integer NOT NULL CHECK (from_part >= 0),
    to_part integer NOT NULL CHECK (to_part > from_part AND to_part <= 1000000000),
    operation text NOT NULL CHECK (operation <> ''),
    allocated boolean NOT NULL,
    PRIMARY KEY (thread_key, span_id, from_part),
    FOREIGN KEY (thread_key, span_id) REFERENCES plow_load.thread_trace_spans (thread_key, id) ON DELETE CASCADE
);

ALTER FUNCTION plow_load.publish_thread_traces(jsonb) RENAME TO store_trace_before_spend_parts;
REVOKE EXECUTE ON FUNCTION plow_load.store_trace_before_spend_parts(jsonb) FROM plow_writer;

CREATE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, plow_load SET temp_file_limit = '256MB' AS $$
DECLARE
    receipt jsonb;
BEGIN
    receipt := plow_load.store_trace_before_spend_parts(batch);
    IF (receipt->>'cutoffMs')::bigint IS DISTINCT FROM (batch->>'cutoffMs')::bigint THEN
        RETURN receipt;
    END IF;

    INSERT INTO plow_load.thread_trace_spend_parts (thread_key, span_id, from_part, to_part, operation, allocated)
    SELECT thread->>'threadKey', part."spanId", part.start, part."end",
           coalesce(nullif(part.investigation, ''), part.operation), coalesce(part.estimated, false)
    FROM jsonb_array_elements(batch->'threads') AS thread
    CROSS JOIN LATERAL jsonb_to_recordset(thread->'spendParts') AS part(
        "spanId" text, start integer, "end" integer, operation text, investigation text, estimated boolean
    )
    ON CONFLICT (thread_key, span_id, from_part) DO NOTHING;
    RETURN receipt;
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_thread_traces(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_thread_traces(jsonb) TO plow_writer;

-- Bend2 publishes the command partition and trace identity. Only PostgreSQL has both current
-- publications at read time. Convert the boundaries to integer nanodollars by subtraction
-- so adjacent parts telescope to the exact receipt amount, including for very small amounts.
CREATE VIEW plow_read.span_operation_spend_allocated AS
SELECT s.session_id, s.event_id, s.timestamp_ms, s.thread_key, s.run_key, s.span_id, s.span_start_ms, s.span_end_ms,
       coalesce(p.operation, s.operation) AS operation, coalesce(p.allocated, false) AS allocated,
       CASE WHEN p.span_id IS NULL THEN s.estimated_usd_nano
            ELSE div(s.estimated_usd_nano::numeric * p.to_part, 1000000000)
               - div(s.estimated_usd_nano::numeric * p.from_part, 1000000000)
       END AS estimated_usd_nano
FROM plow_read.span_operation_spend s
LEFT JOIN plow_load.thread_trace_spend_parts p ON (p.thread_key, p.span_id) = (s.thread_key, s.span_id);

GRANT SELECT ON plow_read.span_operation_spend_allocated TO plow_reader;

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
           sum(s.estimated_usd_nano), count(DISTINCT (s.session_id, s.event_id, s.timestamp_ms)), pr.spend_window_complete,
           min(least(s.timestamp_ms, s.span_start_ms)), max(greatest(s.timestamp_ms + 1, s.span_end_ms)), pr.thread_key
    FROM prs pr JOIN plow_read.span_operation_spend_allocated s ON s.thread_key = pr.thread_key
      AND pr.scope_start_ms IS NOT NULL AND pr.spend_cutoff_ms IS NOT NULL AND s.operation IS NOT NULL
      AND s.timestamp_ms >= greatest(pr.scope_start_ms, pr.spend_start_ms)
      AND s.timestamp_ms < least(pr.merged_ms, pr.spend_cutoff_ms)
    WHERE requested_unit = 'spend' AND s.estimated_usd_nano > 0
    GROUP BY pr.merge_rank, s.operation, pr.spend_window_complete, pr.thread_key
$$;
