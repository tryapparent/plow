WITH publication AS (
 SELECT cutoff_ms,window_start_ms,partial FROM plow_read.timeline_publication
), source AS (
 SELECT r.thread_key AS session_key,r.run_key AS run_span_id,r.start_ms,r.end_ms,r.status,r.blocks
 FROM plow_read.timeline_runs r CROSS JOIN publication p
 WHERE r.status='completed' AND r.thread_key<>'' AND r.run_key<>''
   AND r.start_ms>p.window_start_ms AND r.end_ms<p.cutoff_ms AND r.end_ms>r.start_ms
 ORDER BY r.start_ms DESC,r.thread_key,r.run_key LIMIT 161
)
SELECT jsonb_build_object('publication',(SELECT to_jsonb(p) FROM publication p),
 'runs',coalesce((SELECT jsonb_agg(to_jsonb(s) ORDER BY start_ms,session_key,run_span_id) FROM source s),'[]'::jsonb))::text
