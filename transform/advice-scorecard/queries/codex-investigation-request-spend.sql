-- Replace __FROM_MS__ and __UNTIL_MS__ with the frozen UTC window in epoch milliseconds.
WITH publication AS (
 SELECT greatest(window_start_ms,__FROM_MS__) AS window_start_ms,cutoff_ms,partial,
        pricing_revision,attribution_revision
 FROM plow_read.spend_latest
), candidates AS (
 SELECT r.session_id AS codex_session_id,r.event_id,r.timestamp_ms,r.estimated_usd_nano,r.activity,r.activity_status,
        r.source_action->>'invocationId' AS invocation_id,
        r.reference->>'plowSource' AS usage_source,r.reference->>'timestampNs' AS source_timestamp_ns,
        r.reference->>'lineSha256' AS source_line_sha256,
        r.source_action->'reference'->>'plowSource' AS action_source,
        r.source_action->'reference'->>'timestampNs' AS action_timestamp_ns,
        r.source_action->'reference'->>'lineSha256' AS action_line_sha256
 FROM plow_read.spend_receipts r JOIN publication p USING (cutoff_ms)
 WHERE r.status='estimated' AND r.usage_gap IS FALSE AND r.estimated_usd_nano IS NOT NULL
   AND r.activity='Investigate' AND r.activity_status='classified'
   AND r.session_id<>'' AND r.event_id<>'' AND r.source_action->>'invocationId'<>''
   AND r.reference->>'plowSource'='codex_history' AND r.source_action->'reference'->>'plowSource'='codex_history'
   AND r.reference->>'lineSha256'~'^[0-9a-f]{64}$' AND r.source_action->'reference'->>'lineSha256'~'^[0-9a-f]{64}$'
   AND r.reference->>'timestampNs'~'^[0-9]{7,19}$' AND r.source_action->'reference'->>'timestampNs'~'^[0-9]{7,19}$'
   AND r.timestamp_ms>=p.window_start_ms AND r.timestamp_ms<least(p.cutoff_ms,__UNTIL_MS__)
 ORDER BY r.timestamp_ms DESC,r.session_id,r.event_id LIMIT 161
)
SELECT jsonb_build_object('publication',(SELECT to_jsonb(p) FROM publication p),
 'actions',coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY timestamp_ms,codex_session_id,event_id) FROM candidates c),'[]'::jsonb))::text
