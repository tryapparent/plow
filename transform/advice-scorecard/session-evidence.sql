WITH groups AS (
    SELECT thread_key, id, parent, evidence_id, start_ms, end_ms
    FROM plow_read.thread_trace_spans
    WHERE name = 'Guarded push' AND activity_classification = 'wait_group'
    ORDER BY start_ms DESC, thread_key DESC, id DESC
    LIMIT 80
), observations AS (
    SELECT g.*, r.start_ms AS run_start_ms, r.end_ms AS run_end_ms, r.status AS run_status,
           t.timing_gaps,
           COALESCE(actions.rows, '[]'::jsonb) AS actions
    FROM groups g
    LEFT JOIN plow_read.thread_trace_spans r ON r.thread_key = g.thread_key AND r.id = g.parent
    LEFT JOIN plow_read.thread_trace_threads t ON t.thread_key = g.thread_key
    CROSS JOIN LATERAL (
        SELECT jsonb_agg(to_jsonb(a) ORDER BY a.start_ms, a.id) AS rows
        FROM (
            SELECT s.id, s.evidence_id, s.start_ms, s.end_ms, s.tool_name
            FROM plow_read.thread_trace_spans s
            WHERE s.thread_key = g.thread_key AND s.parent = g.id AND s.source = 'codex_history'
              AND s.name IN ('Wait for process output', 'Poll · guarded push')
            ORDER BY s.start_ms, s.id
            LIMIT 64
        ) a
    ) actions
)
SELECT jsonb_build_object(
    'publication', (SELECT to_jsonb(p) FROM (
        SELECT window_start_ms, cutoff_ms, partial
        FROM plow_read.thread_trace_publication
    ) p),
    'observations', COALESCE((
        SELECT jsonb_agg(to_jsonb(observations) ORDER BY start_ms, thread_key, id)
        FROM observations
    ), '[]'::jsonb)
)::text AS evidence;
