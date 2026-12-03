WITH scope(repository) AS (VALUES (__REPOSITORY__::text)),
health AS (
  SELECT health.*
  FROM plow_read.repository_pr_cycle_time health JOIN scope USING (repository)
),
recovery AS (
  SELECT *
  FROM plow_read.spend_opportunities
  WHERE cutoff_ms - window_start_ms = 86400000
),
recovery_coverage AS (
  SELECT recovery.window_start_ms, recovery.cutoff_ms, recovery.published_at, recovery.available,
         recovery.partial_ci, recovery.partial_targets, recovery.unverified_runs,
         recovery.partial_usage, investigation.spend_source_partial, spend.unresolved_receipts,
         recovery.ambiguous_requests, recovery.ranking_revision
  FROM recovery
  LEFT JOIN plow_read.spend_investigation_coverage investigation USING (cutoff_ms)
  LEFT JOIN plow_read.spend_latest spend USING (cutoff_ms)
  LIMIT 1
),
recovery_candidates AS (
  SELECT workflow_id, recovered_runs, recovered_at_ms AS latest_recovery_ms, matched_requests,
         priced_requests, priced_runs, associated_usd_nano AS estimated_usd_nano,
         CASE WHEN workflow_id ~ '^[0-9]+$' THEN
           format('https://plow.tryapparent.com/app/d/plow-ci-recovery-evidence/ci-recovery-evidence?var-repository=%s&var-workflow=%s&var-cutoff=%s',
                  replace(repository, '/', '%2F'), workflow_id, cutoff_ms)
         END AS evidence_url,
         CASE WHEN example_run_id ~ '^[0-9]+$' AND failed_attempt > 0 THEN
           format('https://github.com/%s/actions/runs/%s/attempts/%s', repository, example_run_id, failed_attempt)
         END AS failed_attempt_url,
         position
  FROM recovery JOIN scope USING (repository)
  ORDER BY position
  LIMIT 3
),
runtime_coverage AS (
  SELECT coverage.window_start_ms, coverage.cutoff_ms, summary.published_at,
         coverage.cutoff_ms - 3600000 AS recent_start_ms,
         CASE WHEN summary.anomaly_revision IN (
           'latest-hour-prior-hourly-total-5-samples-50-percent-v1',
           'latest-hour-prior-hourly-total-5-samples-50-percent-v1-codex-command-elapsed'
         ) THEN coverage.status ELSE 'awaiting_hourly_totals' END AS status,
         coverage.recent_groups, coverage.eligible_groups, summary.anomaly_revision,
         summary.partial AS source_partial, summary.ci_partial
  FROM plow_read.activity_anomaly_coverage coverage
  JOIN plow_read.critical_path_summary summary USING (cutoff_ms)
  WHERE coverage.kind = 'time' AND coverage.cutoff_ms - coverage.window_start_ms = 86400000
),
runtime_leads AS (
  SELECT activity, category, metric, observed AS latest_hour_ms, baseline AS prior_hourly_mean_ms,
         recent_sample_size AS recent_observations, sample_size AS prior_observations,
         recent_per_observation AS recent_mean_ms, prior_per_observation AS prior_mean_ms,
         increase_ms AS added_ms, timestamp_ms AS evidence_time_ms,
         CASE WHEN observed_commit->>'runId' ~ '^[0-9]+$' AND observed_commit->>'attempt' ~ '^[0-9]+$' THEN
           format('https://github.com/%s/actions/runs/%s/attempts/%s',
                  scope.repository, observed_commit->>'runId', observed_commit->>'attempt')
         END AS attempt_url,
         CASE WHEN observed_commit->>'headSha' ~ '^[a-f0-9]{40,64}$' THEN
           format('https://github.com/%s/commit/%s', scope.repository, observed_commit->>'headSha')
         END AS commit_url,
         reference
  FROM plow_read.time_anomalies JOIN runtime_coverage USING (cutoff_ms)
  JOIN scope ON observed_commit->>'repository' = scope.repository
  WHERE runtime_coverage.status = 'outliers' AND increase_ms IS NOT NULL
  ORDER BY increase_ms DESC, activity, category, metric, timestamp_ms DESC
  LIMIT 3
),
runtime_receipts AS (
  SELECT runtime_leads.*,
         CASE WHEN reference->>'plowSource' ~ '^[a-z0-9_]+$'
                AND reference->>'timestampNs' ~ '^[0-9]{16,19}$' THEN
           json_build_object('evidence', json_build_object('datasource', 'plow-source-evidence',
             'queries', json_build_array(json_build_object('refId', 'A',
               'datasource', json_build_object('uid', 'plow-source-evidence', 'type', 'loki'),
               'expr', format('{plow_source=%s%s} | label_format plow_clock=`{{ unixEpochNanos __timestamp__ }}` | plow_clock=%s',
                 to_json(reference->>'plowSource')::text,
                 CASE WHEN nullif(reference->>'plowHour', '') IS NOT NULL
                      THEN ',plow_hour=' || to_json(reference->>'plowHour')::text ELSE '' END,
                 to_json(reference->>'timestampNs')::text))),
             'range', json_build_object('from', ((reference->>'timestampNs')::bigint / 1000000 - 1)::text,
                                        'to', ((reference->>'timestampNs')::bigint / 1000000 + 1)::text)))
         END AS receipt
  FROM runtime_leads
),
spend_coverage AS (
  SELECT coverage.window_start_ms, coverage.cutoff_ms, spend.published_at, coverage.status,
         coverage.eligible_groups, coverage.partial, coverage.source_partial, coverage.unresolved_receipts
  FROM plow_read.activity_anomaly_coverage coverage
  JOIN plow_read.spend_latest spend USING (cutoff_ms)
  WHERE coverage.kind = 'spend' AND coverage.cutoff_ms - coverage.window_start_ms = 86400000
)
SELECT jsonb_build_object(
  'repository', scope.repository,
  'repository_health', jsonb_build_object(
    'status', coalesce((SELECT comparison_status FROM health WHERE period = 'recent'), 'unavailable'),
    'periods', coalesce((SELECT jsonb_object_agg(period, to_jsonb(health) - 'period' - 'repository' -
      CASE WHEN comparison_status IS DISTINCT FROM 'comparable' THEN 'direction' ELSE '' END -
      CASE WHEN spend_comparison_status IS DISTINCT FROM 'comparable' THEN 'spend_direction' ELSE '' END)
      FROM health), '{}'::jsonb),
    'evidence_url', format('https://plow.tryapparent.com/app/d/plow-pr-cycle-evidence/pr-cycle-evidence?var-repository=%s',
                           replace(scope.repository, '/', '%2F'))),
  'persistent_bottlenecks', jsonb_build_object(
    'coverage_scope', 'Fleet publication',
    'coverage', (SELECT to_jsonb(recovery_coverage) FROM recovery_coverage),
    'candidates', coalesce((SELECT jsonb_agg(to_jsonb(recovery_candidates) - 'position' ORDER BY position)
                            FROM recovery_candidates), '[]'::jsonb)),
  'recent_regressions', jsonb_build_object(
    'runtime_comparison_scope', 'Fleet comparison with a representative receipt from this repository',
    'runtime_coverage', (SELECT to_jsonb(runtime_coverage) FROM runtime_coverage),
    'runtime_leads', coalesce((
      SELECT jsonb_agg(to_jsonb(runtime_receipts) - 'reference' - 'receipt' || jsonb_build_object(
        'receipt_url', CASE WHEN receipt IS NOT NULL AND reference->>'lineSha256' ~ '^[a-f0-9]{64}$' THEN
          'https://plow.tryapparent.com/app/d/plow-wait-receipt/wait-anomaly-receipt?digest=' ||
          (reference->>'lineSha256') || '&receipt=' ||
          translate(encode(convert_to(receipt::text, 'UTF8'), 'base64'), E'+/=\n', '-_')
        END) ORDER BY added_ms DESC, activity, category, metric, evidence_time_ms DESC)
      FROM runtime_receipts
    ), '[]'::jsonb),
    'spend_comparison_scope', 'Fleet coverage only. The publication has no repository attribution for spend outliers.',
    'spend_coverage', (SELECT to_jsonb(spend_coverage) FROM spend_coverage))
)::text AS readout
FROM scope;
