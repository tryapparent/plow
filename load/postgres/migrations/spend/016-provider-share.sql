CREATE VIEW plow_read.spend_by_provider AS
SELECT snapshot.window_start_ms, snapshot.cutoff_ms, snapshot.partial, provider.provider,
       provider."requestCount" AS request_count, (snapshot.summary->'totals'->>'usageRequests')::bigint AS eligible_requests
FROM plow_load.spend snapshot
CROSS JOIN LATERAL jsonb_to_recordset(snapshot.summary->'providers') AS provider(provider text, "requestCount" bigint);

GRANT SELECT ON plow_read.spend_by_provider TO plow_reader;
