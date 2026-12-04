-- Replace __FROM_MS__ and __UNTIL_MS__ with the frozen UTC window in epoch milliseconds.
WITH publication AS (
 SELECT greatest(t.window_start_ms,s.window_start_ms,__FROM_MS__) AS window_start_ms,
        least(t.cutoff_ms,s.cutoff_ms) AS cutoff_ms,t.partial OR s.partial AS partial,
        s.pricing_revision,s.attribution_revision
 FROM plow_read.thread_trace_publication t CROSS JOIN plow_read.spend_latest s
), candidates AS (
 SELECT r.thread_key AS session_key,r.run_key AS run_span_id,r.session_id AS codex_session_id,
        r.event_id,r.timestamp_ms,r.estimated_usd_nano,a.id AS action_span_id,a.evidence_id,a.tool_name,
        r.reference->>'timestampNs' AS source_timestamp_ns,
        r.reference->>'lineSha256' AS source_line_sha256
 FROM plow_read.thread_run_spend_receipts r
 JOIN plow_read.thread_trace_spans a ON a.thread_key=r.thread_key
   AND a.id='codex:' || length(r.session_id) || ':' || r.session_id || (r.source_action->>'invocationId')
 JOIN plow_read.thread_trace_spans run ON run.thread_key=r.thread_key AND run.id=r.run_key
 CROSS JOIN publication p
 WHERE a.tool_name='wait' AND a.source='codex_history' AND a.evidence_id<>''
   AND run.source='t3_history' AND run.parent='' AND run.status='completed'
   AND a.start_ms>=run.start_ms AND a.end_ms<=run.end_ms
   AND r.status='estimated' AND r.usage_gap IS FALSE AND r.estimated_usd_nano IS NOT NULL
   AND r.reference->>'lineSha256' ~ '^[0-9a-f]{64}$' AND r.reference->>'timestampNs' ~ '^[0-9]{7,19}$'
   AND r.timestamp_ms>=p.window_start_ms AND r.timestamp_ms<least(p.cutoff_ms,__UNTIL_MS__)
   AND a.start_ms>=p.window_start_ms AND a.end_ms<=least(p.cutoff_ms,__UNTIL_MS__)
 ORDER BY r.timestamp_ms DESC,r.thread_key,r.session_id,r.event_id LIMIT 161
)
SELECT jsonb_build_object('publication',(SELECT to_jsonb(p) FROM publication p),
 'actions',coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY timestamp_ms,session_key,event_id) FROM candidates c),'[]'::jsonb))::text
