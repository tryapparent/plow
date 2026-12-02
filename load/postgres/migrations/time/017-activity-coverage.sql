CREATE VIEW plow_read.activity_anomaly_coverage AS
SELECT 'time'::text AS kind, window_start_ms, cutoff_ms,
       coalesce(summary->'anomalyCoverage'->>'status',
           CASE WHEN partial OR ci_partial THEN 'incomplete_collection' ELSE 'unknown' END) AS status,
       (summary->'anomalyCoverage'->>'recentGroups')::bigint AS recent_groups,
       (summary->'anomalyCoverage'->>'eligibleGroups')::bigint AS eligible_groups,
       partial OR ci_partial AS partial,
       NULL::boolean AS source_partial, NULL::bigint AS unresolved_receipts
FROM plow_load.critical_path_summary
UNION ALL
SELECT 'spend'::text, window_start_ms, cutoff_ms,
       coalesce(summary->'anomalyCoverage'->>'status',
           CASE WHEN partial THEN 'incomplete_collection' ELSE 'unknown' END),
       (summary->'anomalyCoverage'->>'recentGroups')::bigint,
       (summary->'anomalyCoverage'->>'eligibleGroups')::bigint,
       partial, (summary->'anomalyCoverage'->>'sourcePartial')::boolean, unresolved_receipts
FROM plow_load.spend;

CREATE VIEW plow_read.spend_attribution_coverage AS
SELECT publication.window_start_ms, publication.cutoff_ms, publication.partial,
       publication.unresolved_receipts,
       (publication.summary->'totals'->>'pricedRequests')::bigint AS priced_requests,
       (publication.summary->'totals'->>'unpricedReceipts')::bigint AS unpriced_receipts,
       (publication.summary->'totals'->>'unattributedRequests')::bigint AS unattributed_requests,
       coalesce(attribution.amount,0)::bigint AS unattributed_usd_nano
FROM plow_load.spend publication
CROSS JOIN LATERAL (
    SELECT sum((category.totals->>'estimatedUsdNano')::bigint) AS amount
    FROM jsonb_to_recordset(publication.summary->'categories') AS category(activity text, totals jsonb)
    WHERE category.activity = 'Unattributed'
) attribution;

GRANT SELECT ON plow_read.activity_anomaly_coverage, plow_read.spend_attribution_coverage TO plow_reader;
