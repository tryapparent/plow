CREATE TABLE plow_load.ci_verifier (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    cutoff_ms bigint NOT NULL,
    report jsonb NOT NULL,
    published_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK (jsonb_array_length(report->'days') = 7),
    CHECK (jsonb_typeof(report->'receipts') = 'array')
);

CREATE VIEW plow_read.ci_verifier_days AS
SELECT snapshot.cutoff_ms, snapshot.published_at,
       (snapshot.report->>'windowStartMs')::bigint AS window_start_ms,
       (snapshot.report->>'observedFromMs')::bigint AS observed_from_ms,
       (snapshot.report->>'observedThroughMs')::bigint AS observed_through_ms,
       (snapshot.report->>'readPartial')::boolean AS read_partial,
       (snapshot.report->>'conflicts')::integer AS conflicts,
       (snapshot.report->>'rejected')::integer AS rejected,
       day.*
FROM plow_load.ci_verifier snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.report->'days') AS day(
    "dayMs" bigint, "observedAttempts" integer, "reruns" integer, "missingEarlierAttempts" integer,
    "noJob" integer, "skippedJobs" integer, "failedJobs" integer, "missingStepClock" integer,
    "sampleCount" integer, "medianMs" bigint
);

CREATE VIEW plow_read.ci_verifier_receipts AS
SELECT snapshot.cutoff_ms, receipt.*
FROM plow_load.ci_verifier snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.report->'receipts') AS receipt(
    "runId" text, attempt integer, "headSha" text, "observedMs" bigint, "runCreatedMs" bigint,
    "attemptConclusion" text, "attemptCreatedMs" bigint, "attemptStartedMs" bigint, "attemptUpdatedMs" bigint, "lastJobCompletedMs" bigint,
    "attemptQueueMs" bigint, "jobEvidence" text, "jobId" text, "jobConclusion" text,
    "jobCreatedMs" bigint, "jobStartedMs" bigint, "jobCompletedMs" bigint, "jobQueueMs" bigint, "jobRuntimeMs" bigint,
    "stepEvidence" text, "stepNumber" integer, "stepConclusion" text, "stepStartedMs" bigint, "stepCompletedMs" bigint,
    "stepRuntimeMs" bigint, "sampleMs" bigint, "sourceHour" text, "sourceClock" text, "sourceDigest" text
);

CREATE FUNCTION plow_load.publish_ci_verifier(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    stored plow_load.ci_verifier;
    input_cutoff bigint := (batch->>'cutoffMs')::bigint;
BEGIN
    INSERT INTO plow_load.ci_verifier AS publication (cutoff_ms, report)
    VALUES (input_cutoff, batch)
    ON CONFLICT (singleton) DO UPDATE SET cutoff_ms = excluded.cutoff_ms, report = excluded.report,
        published_at = clock_timestamp()
    WHERE publication.cutoff_ms < excluded.cutoff_ms;

    SELECT * INTO STRICT stored FROM plow_load.ci_verifier;
    IF stored.cutoff_ms = input_cutoff AND stored.report IS DISTINCT FROM batch THEN
        RAISE EXCEPTION USING ERRCODE = '23505', MESSAGE = 'CI verifier payload conflicts at the same cutoff';
    END IF;
    RETURN jsonb_build_object('cutoffMs', stored.cutoff_ms, 'publishedAt', stored.published_at);
END;
$$;

REVOKE ALL ON FUNCTION plow_load.publish_ci_verifier(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_ci_verifier(jsonb) TO plow_writer;
GRANT SELECT ON plow_read.ci_verifier_days, plow_read.ci_verifier_receipts TO plow_reader;
