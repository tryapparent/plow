CREATE VIEW plow_read.spend_ci_recovery_receipts AS
SELECT publication.window_start_ms, publication.cutoff_ms, publication.published_at,
       recovery.run->>'repository' AS repository,
       recovery.run->>'workflowId' AS workflow_id,
       recovery.run->>'runId' AS run_id,
       recovery.run->>'headSha' AS head_sha,
       attempt.outcome,
       (attempt.receipt->>'attempt')::bigint AS attempt,
       (attempt.receipt->>'lastJobCompletedMs')::bigint AS last_job_completed_ms,
       attempt.receipt->>'receipt' AS source_receipt
FROM plow_load.spend publication
CROSS JOIN LATERAL jsonb_array_elements(publication.summary->'ciRecoveryEvidence') AS recovery(run)
CROSS JOIN LATERAL (VALUES
    ('failure', recovery.run->'failed'),
    ('success', recovery.run->'recovered')
) AS attempt(outcome, receipt);

GRANT SELECT ON plow_read.spend_ci_recovery_receipts TO plow_reader;
