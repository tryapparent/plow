CREATE VIEW plow_read.ci_verifier_run_cohorts AS
SELECT snapshot.cutoff_ms, cohort.*
FROM plow_load.ci_verifier snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.report->'runCohorts') AS cohort(
    "firstRank" integer, "lastRank" integer, "observedRuns" integer,
    "measuredRuns" integer, "unmeasuredRuns" integer, "medianMs" bigint
);
GRANT SELECT ON plow_read.ci_verifier_run_cohorts TO plow_reader;
