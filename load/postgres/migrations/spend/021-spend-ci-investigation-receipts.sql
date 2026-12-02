CREATE VIEW plow_read.spend_ci_investigation_receipts AS
SELECT publication.window_start_ms, publication.cutoff_ms, publication.published_at,
       evidence."repository" AS repository, evidence."workflowId" AS workflow_id,
       evidence."runId" AS run_id, evidence."headSha" AS head_sha,
       evidence."actionTimestampMs" AS action_timestamp_ms,
       evidence."failedAtMs" AS failed_at_ms, evidence."recoveredAtMs" AS recovered_at_ms,
       evidence."failedAttempt" AS failed_attempt, evidence."failedReceipt" AS failed_receipt,
       evidence."recoveredAttempt" AS recovered_attempt, evidence."recoveredReceipt" AS recovered_receipt,
       evidence."requestedAttempt" AS requested_attempt,
       receipt.session_id, receipt.event_id, receipt.timestamp_ms, receipt.status,
       receipt.estimated_usd_nano, receipt.reference, receipt.source_action
FROM plow_load.spend publication
CROSS JOIN LATERAL jsonb_to_recordset(publication.summary->'ciInvestigationEvidence') AS evidence(
    "repository" text, "workflowId" text, "runId" text, "headSha" text, "actionTimestampMs" bigint,
    "failedAtMs" bigint, "recoveredAtMs" bigint, "failedAttempt" bigint, "failedReceipt" text,
    "recoveredAttempt" bigint, "recoveredReceipt" text, "requestedAttempt" text, "sessionId" text, "eventId" text
)
JOIN plow_read.spend_receipts receipt
  ON receipt.cutoff_ms = publication.cutoff_ms
 AND receipt.session_id = evidence."sessionId"
 AND receipt.event_id = evidence."eventId"
 AND receipt.source_action IS NOT NULL;

CREATE VIEW plow_read.spend_ci_investigation_coverage AS
SELECT cutoff_ms, summary ? 'ciInvestigationEvidence' AS available,
       (summary#>>'{ciInvestigation,ciSourcePartial}')::boolean AS ci_source_partial,
       (summary#>>'{ciInvestigation,spendSourcePartial}')::boolean AS spend_source_partial,
       (summary#>>'{ciInvestigation,targetPartial}')::boolean AS target_partial
FROM plow_load.spend;

GRANT SELECT ON plow_read.spend_ci_investigation_receipts, plow_read.spend_ci_investigation_coverage TO plow_reader;
