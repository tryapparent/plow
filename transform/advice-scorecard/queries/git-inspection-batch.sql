-- Replace __FROM_MS__ and __UNTIL_MS__ with the frozen UTC window in epoch milliseconds.
WITH publication AS (
 SELECT greatest(window_start_ms,__FROM_MS__) AS window_start_ms,
        cutoff_ms,partial
 FROM plow_read.thread_trace_publication
), actions AS (
 SELECT s.thread_key AS session_key, r.id AS run_span_id, s.id AS action_span_id,
        s.evidence_id, s.start_ms, s.end_ms
 FROM plow_read.thread_trace_spans s JOIN plow_read.thread_trace_spans r
   ON r.thread_key=s.thread_key AND r.id=s.parent
 CROSS JOIN publication p
 WHERE s.source='codex_history' AND s.classification='Git inspection' AND r.status='completed'
   AND left(s.id,6)='codex:' AND s.evidence_id<>'' AND s.tool_input<>''
   AND s.tool_input NOT IN ('git status --short --branch','exec_command: git status --short --branch')
   AND s.start_ms>=r.start_ms AND s.end_ms<=r.end_ms
   AND s.start_ms>=p.window_start_ms AND s.start_ms<least(p.cutoff_ms,__UNTIL_MS__)
   AND s.end_ms<=least(p.cutoff_ms,__UNTIL_MS__)
 ORDER BY s.start_ms DESC, s.thread_key DESC, s.id DESC LIMIT 321
)
SELECT jsonb_build_object(
 'publication',(SELECT to_jsonb(p) FROM publication p),
 'actions',coalesce((SELECT jsonb_agg(to_jsonb(actions) ORDER BY start_ms,session_key,action_span_id) FROM actions),'[]'::jsonb)
)::text
