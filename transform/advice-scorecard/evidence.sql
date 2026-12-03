SELECT jsonb_build_object(
    'publication', (
        SELECT to_jsonb(p)
        FROM (
            SELECT cutoff_ms, window_start_ms, read_partial, conflicts, rejected
            FROM plow_read.ci_verifier_days
            LIMIT 1
        ) p
    ),
    'receipts', COALESCE((
        SELECT jsonb_agg(to_jsonb(r) ORDER BY "runCreatedMs", "runId", attempt)
        FROM (
            SELECT "runCreatedMs", "runId", attempt, "headSha", "jobId", "stepNumber",
                   "sourceDigest", "sourceClock", "sourceHour", "sampleMs"
            FROM plow_read.ci_verifier_receipts
            ORDER BY "runCreatedMs" DESC, "runId" DESC, attempt DESC
            LIMIT 80
        ) r
    ), '[]'::jsonb)
)::text AS evidence;
