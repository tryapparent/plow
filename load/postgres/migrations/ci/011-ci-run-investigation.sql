CREATE VIEW plow_read.ci_run_investigation AS
SELECT snapshot.cutoff_ms, snapshot.published_at,
       (snapshot.report->>'windowStartMs')::bigint AS window_start_ms,
       (snapshot.report->>'readPartial')::boolean AS read_partial,
       (snapshot.report->>'conflicts')::integer AS conflicts,
       (snapshot.report->>'rejected')::integer AS rejected,
       'tryapparent/plow'::text AS repository, '434142952'::text AS workflow_id,
       'push'::text AS event, 'main'::text AS branch,
       receipt."runId" AS run_id, receipt.attempt, receipt."headSha" AS head_sha,
       receipt."attemptConclusion" AS conclusion, receipt."runCreatedMs" AS run_created_ms,
       receipt."attemptStartedMs" AS attempt_started_ms,
       receipt."lastJobCompletedMs" AS last_job_completed_ms,
       receipt."attemptQueueMs" AS attempt_queue_ms,
       receipt."runToLastJobMs" AS run_to_last_job_ms, receipt.jobs,
       receipt."jobSummary"->'started' AS started_jobs, receipt."jobSummary"->'last' AS last_jobs,
       format('https://github.com/tryapparent/plow/actions/runs/%s/attempts/%s', receipt."runId", receipt.attempt) AS run_url,
       receipt."sourceHour" AS source_hour, receipt."sourceClock" AS source_clock,
       receipt."sourceDigest" AS source_digest
FROM plow_load.ci_verifier snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.report->'receipts') AS receipt(
    "runId" text, attempt integer, "headSha" text, "runCreatedMs" bigint,
    "attemptConclusion" text, "attemptStartedMs" bigint, "lastJobCompletedMs" bigint,
    "attemptQueueMs" bigint, "runToLastJobMs" bigint, jobs jsonb, "jobSummary" jsonb,
    "sourceHour" text, "sourceClock" text, "sourceDigest" text
);

GRANT SELECT ON plow_read.ci_run_investigation TO plow_reader;
