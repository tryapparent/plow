WITH request AS (
  SELECT __FROM__::bigint AS start_ms, __TO__::bigint AS end_ms,
         __REPOSITORY__::text AS repository, __PRECEDING__::text AS preceding
), keys(thread_key) AS (VALUES __THREADS__),
runs AS MATERIALIZED (
  SELECT span.thread_key, span.id, span.start_ms, span.end_ms, span.status
  FROM keys JOIN plow_read.thread_trace_spans span USING (thread_key)
  CROSS JOIN request
  WHERE span.source IN ('t3_history', 'codex_history') AND span.id LIKE 'run:%' AND span.parent = ''
    AND span.start_ms < request.end_ms AND span.end_ms > request.start_ms
  ORDER BY span.thread_key, span.start_ms, span.id
  LIMIT 257
), pr_samples AS MATERIALIZED (
  SELECT sample.thread_key, sample.repository, sample.pr_number, sample.merged_ms, sample.cutoff_ms
  FROM plow_read.repository_pr_cycle_samples sample JOIN keys USING (thread_key)
  CROSS JOIN request
  WHERE sample.merged_ms >= request.start_ms AND sample.merged_ms < request.end_ms
    AND sample.pr_number ~ '^[0-9]+$' AND sample.repository ~ '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$'
), path AS MATERIALIZED (
  SELECT slice.thread_key, slice.classification, slice.start_ms, slice.end_ms,
         substring(span.url FROM '^https://github[.]com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/pull/[0-9]+$') AS pull
  FROM keys JOIN plow_read.thread_critical_path slice USING (thread_key)
  CROSS JOIN request
  LEFT JOIN plow_read.thread_trace_spans span ON span.thread_key = slice.thread_key AND span.id = slice.span_id
  WHERE slice.start_ms < request.end_ms AND slice.end_ms > request.start_ms
    AND slice.end_ms > slice.start_ms
    AND EXISTS (SELECT FROM runs WHERE runs.thread_key = slice.thread_key)
  ORDER BY slice.thread_key, slice.start_ms
  LIMIT 2049
), repository_links AS (
  SELECT thread_key, repository FROM pr_samples
  UNION
  SELECT thread_key, substring(pull FROM '^https://github[.]com/([^/]+/[^/]+)/pull/') FROM path WHERE pull IS NOT NULL
), selected AS (
  SELECT keys.thread_key, threads.unknown, to_jsonb(threads)->'timing_gap_windows' AS timing_gap_windows,
    request.start_ms, request.end_ms,
    CASE
      WHEN NOT EXISTS (SELECT FROM runs WHERE runs.thread_key = keys.thread_key) THEN 'no_matching_run'
      WHEN request.repository IS NULL THEN 'matched'
      WHEN EXISTS (
        SELECT FROM repository_links link WHERE link.thread_key = keys.thread_key
          AND lower(link.repository) <> request.repository
      ) THEN 'repository_scope_conflict'
      WHEN EXISTS (SELECT FROM repository_links link WHERE link.thread_key = keys.thread_key) THEN 'matched'
      ELSE 'repository_link_unavailable'
    END AS scope_status
  FROM keys CROSS JOIN request
  LEFT JOIN plow_read.thread_trace_threads threads USING (thread_key)
), sessions AS (
  SELECT selected.thread_key, selected.scope_status, selected.unknown AS unknown_timing_in_trace,
    selected.timing_gap_windows,
    (SELECT jsonb_agg(to_jsonb(runs) - 'thread_key' ORDER BY start_ms, id)
      FROM runs WHERE thread_key = selected.thread_key AND selected.scope_status = 'matched') AS runs,
    (SELECT jsonb_agg(to_jsonb(path) - 'thread_key' ORDER BY start_ms)
      FROM path WHERE thread_key = selected.thread_key AND selected.scope_status = 'matched') AS slices,
    (SELECT jsonb_agg(to_jsonb(pr_samples) - 'thread_key' ORDER BY merged_ms, repository, pr_number)
      FROM pr_samples WHERE thread_key = selected.thread_key AND selected.scope_status = 'matched') AS merges,
    (SELECT jsonb_agg(to_jsonb(spent) - 'thread_key' ORDER BY spent.run_start_ms, spent.run_key)
      FROM plow_read.thread_run_spend spent JOIN runs ON runs.thread_key = spent.thread_key AND runs.id = spent.run_key
      WHERE spent.thread_key = selected.thread_key AND selected.scope_status = 'matched'
        AND runs.start_ms >= selected.start_ms AND runs.end_ms <= selected.end_ms
    ) AS spend
  FROM selected
)
SELECT jsonb_build_object(
  'repository_score', (SELECT jsonb_build_object(
     'plant_bps', p.plant_bps, 'quality_bps', p.quality_bps, 'cutoff_ms', p.cutoff_ms, 'preceding', p.preceding)
    FROM plow_read.repository_plant_cohorts p JOIN request
      ON p.repository = request.repository AND p.preceding = request.preceding),
  'trace', (SELECT to_jsonb(p) - 'diagnostics' || jsonb_build_object(
     'diagnostics_available', diagnostics->'inputAvailable',
     'revision_conflicts', diagnostics->'revisionConflicts')
    FROM plow_read.thread_trace_publication p),
  'slice_limit_reached', (SELECT count(*) >= 2049 FROM path),
  'run_limit_reached', (SELECT count(*) >= 257 FROM runs),
  'sessions', (SELECT jsonb_agg(to_jsonb(s) ORDER BY s.thread_key) FROM sessions s)
)::text AS readout;
