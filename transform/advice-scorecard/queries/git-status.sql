WITH actions AS (
 SELECT s.thread_key AS session_key, r.id AS run_span_id, s.id AS action_span_id,
        s.evidence_id, s.start_ms, s.end_ms
 FROM plow_read.thread_trace_spans s JOIN plow_read.thread_trace_spans r
   ON r.thread_key=s.thread_key AND r.id=s.parent
 WHERE s.source='codex_history' AND s.classification='Git inspection' AND r.status='completed'
   AND left(s.id,6)='codex:' AND s.evidence_id<>''
   AND s.tool_input IN ('git status --short --branch','exec_command: git status --short --branch')
   AND s.start_ms>=r.start_ms AND s.end_ms<=r.end_ms
 ORDER BY s.start_ms DESC, s.thread_key DESC, s.id DESC LIMIT 81
)
SELECT jsonb_build_object(
 'publication',(SELECT to_jsonb(p) FROM (
   SELECT cutoff_ms,window_start_ms,partial FROM plow_read.thread_trace_publication) p),
 'actions',coalesce((SELECT jsonb_agg(to_jsonb(actions) ORDER BY start_ms,session_key,action_span_id) FROM actions),'[]'::jsonb)
)::text
