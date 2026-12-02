CREATE VIEW plow_read.spend_ci_child_receipts AS
SELECT attempt.cutoff_ms, attempt.repository, attempt.workflow_id, attempt.run_id,
       attempt.attempt, attempt.head_sha, attempt.source_receipt,
       publication.summary ? 'ciRecoveryChildren' AS child_read_available,
       evidence."host" AS host, evidence."scanPartial" AS scan_partial,
       evidence."jobInventoryComplete" AS job_inventory_complete,
       evidence."conflictingChildren" AS conflicting_children,
       child."jobId" AS job_id, child."stepNumber" AS step_number,
       child."label" AS hosted_label, child."conclusion" AS conclusion,
       child."startedMs" AS started_ms, child."completedMs" AS completed_ms,
       child."observedMs" AS observed_ms, child."eventId" AS event_id, child."reference" AS reference
FROM plow_load.spend publication
JOIN plow_read.spend_ci_recovery_receipts attempt
  ON publication.cutoff_ms = attempt.cutoff_ms AND attempt.outcome = 'failure'
LEFT JOIN LATERAL jsonb_to_recordset(publication.summary->'ciRecoveryChildren') AS evidence(
  repository text, "runId" text, "headSha" text, attempt bigint, host text, "scanPartial" boolean,
  "jobInventoryComplete" boolean, "conflictingChildren" bigint, children jsonb
) ON (evidence.repository, evidence."runId", evidence."headSha", evidence.attempt) =
     (attempt.repository, attempt.run_id, attempt.head_sha, attempt.attempt)
LEFT JOIN LATERAL jsonb_to_recordset(evidence.children) AS child(
  "jobId" text, "stepNumber" bigint, label text, conclusion text, "startedMs" bigint,
  "completedMs" bigint, "observedMs" bigint, "eventId" text, reference jsonb
) ON true;

GRANT SELECT ON plow_read.spend_ci_child_receipts TO plow_reader;
