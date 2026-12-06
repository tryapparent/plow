ALTER TABLE plow_load.thread_trace_threads ADD COLUMN timing_gap_origins jsonb;

CREATE OR REPLACE VIEW plow_read.thread_trace_threads AS
SELECT thread_key, unknown, timing_gaps, timing_gap_windows, timing_gap_origins FROM plow_load.thread_trace_threads;

ALTER FUNCTION plow_load.publish_thread_traces(jsonb) RENAME TO store_trace_before_gap_origins;
REVOKE EXECUTE ON FUNCTION plow_load.store_trace_before_gap_origins(jsonb) FROM plow_writer;

CREATE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, plow_load SET temp_file_limit = '256MB' AS $$
DECLARE
    receipt jsonb;
BEGIN
    receipt := plow_load.store_trace_before_gap_origins(batch);
    IF (receipt->>'cutoffMs')::bigint IS DISTINCT FROM (batch->>'cutoffMs')::bigint THEN
        RETURN receipt;
    END IF;

    IF EXISTS (
        SELECT FROM jsonb_array_elements(batch->'threads') AS thread
        WHERE thread ? 'timingGapOrigins'
          AND CASE WHEN jsonb_typeof(thread->'timingGapOrigins') IS DISTINCT FROM 'array'
                     OR jsonb_typeof(thread->'timingGapWindows') IS DISTINCT FROM 'array' THEN true
                   ELSE jsonb_array_length(thread->'timingGapOrigins') <> jsonb_array_length(thread->'timingGapWindows')
              END
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Timing gap origins do not match the published windows';
    END IF;

    IF EXISTS (
        SELECT FROM jsonb_array_elements(batch->'threads') AS thread
        CROSS JOIN LATERAL jsonb_array_elements(thread->'timingGapOrigins') AS origin
        WHERE jsonb_typeof(origin) <> 'object'
           OR origin - ARRAY['scope', 'repository', 'headSha'] <> '{}'::jsonb
           OR coalesce(origin->>'scope', '') NOT IN ('local', 'github_actions', 'unknown')
           OR jsonb_typeof(origin->'repository') IS DISTINCT FROM 'string'
           OR jsonb_typeof(origin->'headSha') IS DISTINCT FROM 'string'
           OR char_length(origin->>'repository') > 255 OR char_length(origin->>'headSha') > 128
           OR (origin->>'scope' <> 'github_actions' AND (origin->>'repository' <> '' OR origin->>'headSha' <> ''))
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid timing gap origin';
    END IF;

    UPDATE plow_load.thread_trace_threads AS stored
    SET timing_gap_origins = thread->'timingGapOrigins'
    FROM jsonb_array_elements(batch->'threads') AS thread
    WHERE stored.thread_key = thread->>'threadKey'
      AND stored.timing_gap_origins IS DISTINCT FROM thread->'timingGapOrigins';
    RETURN receipt;
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_thread_traces(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_thread_traces(jsonb) TO plow_writer;

-- The investigation includes CI after merge only for the exact landed head.
-- Keep earlier snapshots conservative when their gap origins are unavailable.
CREATE OR REPLACE VIEW plow_read.repository_pr_overview AS
WITH landed AS MATERIALIZED (
    SELECT repository, "prNumber" AS pr_number, "threadKey" AS thread_key, min("mergeSha") AS sha
    FROM plow_read.pr_merge_identity
    GROUP BY 1, 2, 3
    HAVING count(*) = 1
)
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
             SELECT
             FROM jsonb_array_elements(thread.timing_gap_windows) WITH ORDINALITY AS gap(bounds, position)
             CROSS JOIN LATERAL (VALUES (thread.timing_gap_origins -> ((gap.position - 1)::integer))) AS source(origin)
             WHERE ((gap.bounds->>'toMs')::bigint = 0 OR (gap.bounds->>'toMs')::bigint > rank."startMs")
               AND ((gap.bounds->>'fromMs')::bigint = 0 OR (gap.bounds->>'fromMs')::bigint < sample.merged_ms
                 OR CASE source.origin->>'scope'
                    WHEN 'local' THEN false
                    WHEN 'github_actions' THEN
                        CASE
                        WHEN source.origin->>'repository' ~ '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
                         AND lower(source.origin->>'repository') <> lower(sample.repository) THEN false
                        WHEN source.origin->>'headSha' ~ '^[0-9a-f]{40}$'
                         AND landed.sha <> source.origin->>'headSha' THEN false
                        ELSE true
                        END
                    WHEN 'unknown' THEN true
                    ELSE EXISTS (
                        SELECT FROM jsonb_to_recordset(thread.timing_gaps) AS reasons(reason text)
                        WHERE starts_with(reasons.reason, 'github_actions_')
                    )
                    END)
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
LEFT JOIN plow_read.thread_trace_threads thread ON thread.thread_key = sample.thread_key
LEFT JOIN landed ON (landed.repository, landed.pr_number, landed.thread_key) =
    (sample.repository, sample.pr_number, sample.thread_key);
