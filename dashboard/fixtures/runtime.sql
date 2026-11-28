CREATE SCHEMA plow_read;

CREATE TABLE plow_read.snapshots (
  snapshot_id bigint PRIMARY KEY,
  version integer NOT NULL,
  window_start_ms bigint,
  cutoff_ms bigint,
  published_at timestamptz NOT NULL,
  coverage jsonb NOT NULL,
  active_thread_count bigint NOT NULL
);
CREATE VIEW plow_read.latest_snapshot AS
SELECT * FROM plow_read.snapshots
ORDER BY cutoff_ms DESC, snapshot_id DESC LIMIT 1;
CREATE TABLE plow_read.rankings (
  snapshot_id bigint NOT NULL REFERENCES plow_read.snapshots,
  rank integer NOT NULL,
  category text NOT NULL,
  runtime_ms bigint NOT NULL,
  execution_count bigint NOT NULL,
  affected_thread_count bigint NOT NULL,
  PRIMARY KEY (snapshot_id, rank)
);
CREATE TABLE plow_read.invocations (
  snapshot_id bigint NOT NULL REFERENCES plow_read.snapshots,
  source text NOT NULL,
  session_id text NOT NULL,
  invocation_id text NOT NULL,
  thread_id text,
  start_ms bigint,
  end_ms bigint,
  duration_ms bigint,
  category text,
  evidence jsonb NOT NULL,
  PRIMARY KEY (snapshot_id, source, session_id, invocation_id)
);

WITH clock AS (SELECT floor(extract(epoch FROM now()) * 1000)::bigint AS ms)
INSERT INTO plow_read.snapshots
SELECT 41, 1, ms - 86400000, ms - 3600000, now() - interval '59 minutes', '{"partial":true,"measuredExecutionCount":5,"unknownTimingCount":1,"unclassifiedExecutionCount":0,"unattributedExecutionCount":1}', 10 FROM clock;
INSERT INTO plow_read.rankings VALUES
  (41, 1, 'Compound shell invocation', 54000, 2, 2),
  (41, 2, 'GitHub Actions operation', 26000, 1, 1),
  (41, 3, 'Git inspection', 8000, 1, 1),
  (41, 4, 'File inspection', 3000, 1, 1);

INSERT INTO plow_read.invocations
SELECT s.snapshot_id, item.source, item.session_id, item.invocation_id, item.thread_id,
       s.cutoff_ms - 60000, s.cutoff_ms - 60000 + item.duration_ms, item.duration_ms, item.category, item.evidence::jsonb
FROM plow_read.snapshots s CROSS JOIN (VALUES
  ('codex_history', 'fixture-session-A', 'fixture-exec/1', 'fixture-thread-A', 48000, 'Compound shell invocation',
   '{"receipts":[{"eventId":"fixture-event-A","kind":"start","reference":{"version":1,"plowSource":"codex_history","plowHour":"fixture-hour","timestampNs":"1750000000000000000","lineSha256":"1111111111111111111111111111111111111111111111111111111111111111"}},{"eventId":"fixture-event-B","kind":"end","reference":null}]}'),
  ('codex_history', 'fixture-session-B', 'fixture-exec/1', 'fixture-thread-B', 6000, 'Compound shell invocation',
   '{"receipts":[{"eventId":"fixture-event-C","kind":"start","reference":{"version":1,"plowSource":"codex_history","plowHour":"fixture-hour","timestampNs":"1750000000000000000","lineSha256":"2222222222222222222222222222222222222222222222222222222222222222"}},{"eventId":"fixture-event-D","kind":"end","reference":null}]}'),
  ('codex_history', 'fixture-session-A', 'fixture-exec/unknown', null, null, 'Compound shell invocation',
   '{"receipts":[{"eventId":"fixture-event-E","kind":"start","reference":null}]}'),
  ('codex_history', 'fixture-session-C', 'fixture-mcp', 'fixture-thread-C', 26000, 'GitHub Actions operation',
   '{"receipts":[{"eventId":"fixture-event-F","kind":"start","reference":null},{"eventId":"fixture-event-G","kind":"end","reference":null}]}'),
  ('codex_history', 'fixture-session-D', 'fixture-lookup', 'fixture-thread-D', 8000, 'Git inspection',
   '{"receipts":[{"eventId":"fixture-event-H","kind":"start","reference":null},{"eventId":"fixture-event-I","kind":"end","reference":null}]}'),
  ('codex_history', 'fixture-session-D', 'fixture-files', 'fixture-thread-D', 3000, 'File inspection',
   '{"receipts":[{"eventId":"fixture-event-J","kind":"start","reference":null},{"eventId":"fixture-event-K","kind":"end","reference":null}]}')
) AS item(source, session_id, invocation_id, thread_id, duration_ms, category, evidence);

CREATE ROLE plow_reader;
CREATE ROLE plow_dashboard LOGIN IN ROLE plow_reader;
ALTER ROLE plow_dashboard SET statement_timeout = '5s';
GRANT USAGE ON SCHEMA plow_read TO plow_reader;
GRANT SELECT ON ALL TABLES IN SCHEMA plow_read TO plow_reader;
