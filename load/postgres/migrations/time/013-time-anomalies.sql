CREATE VIEW plow_read.time_anomalies AS
SELECT publication.cutoff_ms, row.metric, row.category, row.activity, row."at" AS timestamp_ms,
       row.observed, row.baseline, row."sampleSize" AS sample_size,
       row."deviationBasisPoints" AS deviation_basis_points, row.reference,
       publication.summary->>'anomalyRevision' AS anomaly_revision
FROM plow_load.critical_path_summary publication
CROSS JOIN LATERAL jsonb_to_recordset(publication.summary->'anomalies') AS row(
    metric text, category text, activity text, "at" bigint, observed bigint,
    baseline bigint, "sampleSize" bigint, "deviationBasisPoints" bigint, reference jsonb
);

GRANT SELECT ON plow_read.time_anomalies TO plow_reader;
