CREATE OR REPLACE VIEW plow_read.critical_path_summary AS
SELECT window_start_ms, cutoff_ms, partial, ci_partial, summary->'total' AS total, published_at,
       summary->>'anomalyRevision' AS anomaly_revision
FROM plow_load.critical_path_summary;

CREATE OR REPLACE VIEW plow_read.time_anomalies AS
SELECT publication.cutoff_ms, row.metric, row.category, row.activity, row."at" AS timestamp_ms,
       row.observed, row.baseline, row."sampleSize" AS sample_size,
       row."deviationBasisPoints" AS deviation_basis_points, row.reference,
       publication.summary->>'anomalyRevision' AS anomaly_revision,
       row.increase AS increase_ms
FROM plow_load.critical_path_summary publication
CROSS JOIN LATERAL jsonb_to_recordset(publication.summary->'anomalies') AS row(
    metric text, category text, activity text, "at" bigint, observed bigint,
    baseline bigint, "sampleSize" bigint, "deviationBasisPoints" bigint, reference jsonb, increase bigint
);
