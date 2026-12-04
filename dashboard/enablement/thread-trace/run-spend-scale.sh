compose exec -T postgres sh -ec '
  export PGPASSWORD=$(cat /run/secrets/plow_pg_admin)
  exec psql -X -qw -v ON_ERROR_STOP=1 -v start="$1" -h 127.0.0.1 -U postgres -d plow
' _ "$start" <<'SQL'
INSERT INTO plow_load.thread_trace_threads (thread_key, unknown)
SELECT 'scale:thread-' || thread, 0 FROM generate_series(1, 120) thread;

INSERT INTO plow_load.thread_trace_spans
    (thread_key, id, parent, name, source, evidence_id, status, start_ms, end_ms, url)
SELECT 'scale:thread-' || thread, 'run:scale-' || run, '', 'Agent run', 't3_history', 'run-' || run,
       'completed', :start + run * 3000, :start + run * 3000 + 2999, ''
FROM generate_series(1, 120) thread CROSS JOIN generate_series(1, 20) run
UNION ALL
SELECT 'scale:thread-' || thread, 'codex:' || length(session) || ':' || session || call,
       'run:scale-' || ((n-1)/20+1),
       CASE WHEN thread = 2 AND n <= 62 THEN 'Fixture code search' ELSE 'exec' END, 'codex_history', call, 'completed', clock, clock+1, ''
FROM generate_series(1, 120) thread CROSS JOIN generate_series(1, 400) n
CROSS JOIN LATERAL (
    SELECT 'scale-session-' || thread AS session, 'scale-call-' || n AS call,
           CAST(:start AS bigint) + ((n-1)/20+1)*3000+(n%20)*10+10 AS clock
) keys;

INSERT INTO plow_load.thread_trace_spans
    (thread_key, id, parent, name, source, evidence_id, status, start_ms, end_ms, url)
VALUES
    ('fixture:thread-selected', 'run:empty', '', 'Agent run', 't3_history', 'empty', 'completed',
        :start+80000, :start+85000, ''),
    ('fixture:thread-selected', 'codex:15:fixture-sessioncall-global', 'run:fixture-run', 'exec',
        'codex_history', 'call-global', 'completed', :start+50000, :start+50100, ''),
    ('scale:thread-1', 'codex:15:fixture-sessioncall-global', 'run:scale-16', 'exec',
        'codex_history', 'call-global', 'completed', :start+50000, :start+50100, '');

UPDATE plow_load.thread_trace_publication SET partial = false;
ANALYZE plow_load.thread_trace_spans;
SQL
