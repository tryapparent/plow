-- Run against the published read views in each isolated environment.
WITH samples AS (
    SELECT s.*, m."mergeSha" AS merge_sha
    FROM plow_read.repository_pr_cycle_samples s
    LEFT JOIN plow_read.pr_merge_identity m
      ON m.repository = s.repository AND m."prNumber" = s.pr_number AND m."mergedMs" = s.merged_ms
    WHERE s.repository = :'repository'
      AND (s.merged_ms >= :'since_ms'::bigint OR s.merged_ms IS NULL)
), publication AS (
    SELECT (extract(epoch FROM max(cutoff)) * 1000)::bigint AS cutoff_ms, bool_or(partial) AS partial
    FROM plow_read.pr_cycle_time
), lanes AS (
    SELECT bool_or(c.thread_partial) AS thread_partial, bool_or(c.usage_partial) AS usage_partial
    FROM plow_read.repository_plant_cohorts c
    JOIN publication p USING (cutoff_ms)
    WHERE c.repository = :'repository'
)
SELECT jsonb_build_object(
    'cutoffMs', publication.cutoff_ms,
    'coverage', jsonb_build_object('mergePartial', publication.partial,
        'threadPartial', lanes.thread_partial, 'usagePartial', lanes.usage_partial),
    'rows', COALESCE(
      (SELECT jsonb_agg(to_jsonb(s) ORDER BY s.repository, s.pr_number) FROM samples s), '[]'::jsonb)
)
FROM publication CROSS JOIN lanes;
