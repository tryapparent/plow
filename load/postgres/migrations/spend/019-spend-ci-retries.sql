CREATE VIEW plow_read.spend_ci_retries AS
SELECT publication.window_start_ms, publication.cutoff_ms, publication.published_at,
       publication.summary ? 'ciRetries' AS available,
       (publication.summary#>>'{ciRetries,partial}')::boolean AS partial,
       (publication.summary#>>'{ciRetries,conflictingAttempts}')::bigint AS conflicting_attempts,
       (publication.summary#>>'{ciRetries,attemptsWithoutCompletionClock}')::bigint AS attempts_without_completion_clock,
       jsonb_array_length(publication.summary#>'{ciRetries,groups}') AS recurring_workflows,
       row.position, row.grouping->>'repository' AS repository, row.grouping->>'workflowId' AS workflow_id,
       (row.grouping->>'recoveredRuns')::bigint AS recovered_runs,
       row.grouping->>'exampleRunId' AS example_run_id,
       (row.grouping->>'failedAttempt')::bigint AS failed_attempt,
       (row.grouping->>'recoveredAtMs')::bigint AS recovered_at_ms
FROM plow_load.spend publication
LEFT JOIN LATERAL jsonb_array_elements(publication.summary#>'{ciRetries,groups}')
  WITH ORDINALITY AS row(grouping, position) ON true;

GRANT SELECT ON plow_read.spend_ci_retries TO plow_reader;
