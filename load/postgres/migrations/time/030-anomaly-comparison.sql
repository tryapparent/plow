CREATE OR REPLACE VIEW plow_read.time_anomalies AS
SELECT publication.cutoff_ms, row.metric, row.category, row.activity, row."at" AS timestamp_ms,
       row.observed, row.baseline, row."sampleSize" AS sample_size,
       row."deviationBasisPoints" AS deviation_basis_points, row.reference,
       publication.summary->>'anomalyRevision' AS anomaly_revision,
       row.increase AS increase_ms,
       (row.comparison->>'recentSampleSize')::bigint AS recent_sample_size,
       (row.comparison->>'priorPerObservation')::bigint AS prior_per_observation,
       (row.comparison->>'recentPerObservation')::bigint AS recent_per_observation,
       nullif(row."observedCommit", 'null'::jsonb) AS observed_commit
FROM plow_load.critical_path_summary publication
CROSS JOIN LATERAL jsonb_to_recordset(publication.summary->'anomalies') AS row(
    metric text, category text, activity text, "at" bigint, observed bigint,
    baseline bigint, "sampleSize" bigint, "deviationBasisPoints" bigint, reference jsonb, increase bigint,
    comparison jsonb, "observedCommit" jsonb
);

CREATE OR REPLACE VIEW plow_read.spend_anomalies AS
SELECT publication.cutoff_ms, row.metric, row.category, row.activity, row."timestampMs" AS timestamp_ms,
       row.observed, row.baseline, row."sampleSize" AS sample_size,
       row."deviationBasisPoints" AS deviation_basis_points, row.reference,
       publication.summary->>'anomalyRevision' AS anomaly_revision,
       (row.comparison->>'recentSampleSize')::bigint AS recent_sample_size,
       (row.comparison->>'priorPerObservation')::bigint AS prior_per_observation,
       (row.comparison->>'recentPerObservation')::bigint AS recent_per_observation
FROM plow_load.spend publication
CROSS JOIN LATERAL jsonb_to_recordset(publication.summary->'anomalies') AS row(
    metric text, category text, activity text, "timestampMs" bigint, observed bigint,
    baseline bigint, "sampleSize" bigint, "deviationBasisPoints" bigint, reference jsonb, comparison jsonb
);
