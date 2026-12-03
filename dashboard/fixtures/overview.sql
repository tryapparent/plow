CREATE TABLE plow_read.overview_snapshots (
  snapshot_id bigint PRIMARY KEY,
  version integer NOT NULL,
  window_start_ms bigint NOT NULL,
  cutoff_ms bigint NOT NULL,
  published_at timestamptz NOT NULL,
  coverage jsonb NOT NULL,
  denominator_ms bigint,
  measured_ms bigint,
  gap_ms bigint,
  work_share_ratio numeric,
  measured_thread_count bigint
);

CREATE VIEW plow_read.latest_overview AS
SELECT * FROM plow_read.overview_snapshots ORDER BY cutoff_ms DESC, version DESC LIMIT 1;

CREATE TABLE plow_read.overview_operations (
  snapshot_id bigint NOT NULL,
  category text NOT NULL,
  operation text NOT NULL,
  runtime_ms bigint,
  execution_count bigint
);

CREATE TABLE plow_read.overview_active_threads (
  snapshot_id bigint NOT NULL,
  thread_key text NOT NULL,
  title text,
  status text,
  observed_at timestamptz NOT NULL
);

CREATE TABLE plow_read.overview_thread_phases (
  snapshot_id bigint NOT NULL,
  thread_key text NOT NULL,
  phase text,
  phase_start timestamptz,
  phase_end timestamptz,
  phase_index bigint NOT NULL
);

INSERT INTO plow_read.overview_snapshots
SELECT id, CASE WHEN id = 56 THEN 1 WHEN id = 63 THEN 3 ELSE 2 END, cutoff - 86400000, cutoff, now(),
       CASE WHEN id = 63 THEN '{"partial":true}'::jsonb ELSE '{}'::jsonb END,
       NULL, NULL, NULL, share, measured_count
FROM (VALUES
  (56, 518400000, 0.54, 3), (57, 432000000, 0.61, 4), (58, 345600000, 0.59, 4),
  (59, 259200000, 0.71, 3), (60, 172800000, 0.66, 4),
  (61, 10800000, 0.625, 2), (62, 7200000, NULL, 0), (63, 1000, 0.75, 3)
) AS fixture(id, age, share, measured_count)
CROSS JOIN LATERAL (SELECT (extract(epoch FROM now()) * 1000)::bigint - age AS cutoff) AS clock;

INSERT INTO plow_read.overview_snapshots
SELECT 55, 2, window_start_ms, cutoff_ms, published_at, coverage, denominator_ms,
       measured_ms, gap_ms, 0.98, measured_thread_count
FROM plow_read.overview_snapshots WHERE snapshot_id = 63;

INSERT INTO plow_read.overview_operations VALUES
  (60, 'Command execution', 'Command execution', 180000, 2),
  (61, 'Agent work', 'Old operation', 1200000, 7),
  (63, 'Command execution', 'Command execution', 2880000, 6),
  (63, 'Provider run', 'Provider run', 720000, 3),
  (63, 'CI', 'verify · Job queue', 420000, 2),
  (63, 'Tool activity', 'Tool call', 900000, 3),
  (63, 'CI', 'verify · Job execution', 2160000, 2),
  (63, 'Outside runs', 'Between recorded runs', 8640000, 2),
  (63, 'CI', 'Unmeasured operation', NULL, 1);

INSERT INTO plow_read.overview_active_threads
SELECT snapshot_id, thread_key, title, status, to_timestamp((cutoff_ms - delay) / 1000.0)
FROM (VALUES
  (61, 'fixture-old', 'Old thread', 'running', 0),
  (63, 'fixture-a', 'Fixture thread', 'running', 0),
  (63, 'fixture-b', 'Fixture thread', 'waiting_for_approval', 0),
  (63, 'fixture-missing', 'Fixture thread missing a start', 'running', 1000),
  (63, 'fixture-unknown', 'Fixture thread without a phase', 'unknown', 69000)
) AS fixture(snapshot_id, thread_key, title, status, delay)
JOIN plow_read.overview_snapshots USING (snapshot_id);

INSERT INTO plow_read.overview_thread_phases VALUES
  (61, 'fixture-old', 'provider', now() - interval '20 minutes', now() - interval '10 minutes', 1),
  (63, 'fixture-a', 'admission', now() - interval '20 minutes', now() - interval '15 minutes', 1),
  (63, 'fixture-a', 'provider', now() - interval '12 minutes', now() - interval '1 minute', 2),
  (63, 'fixture-b', 'provider', now() - interval '9 minutes', now() - interval '2 minutes', 1),
  (63, 'fixture-b', 'waiting_for_approval', now() - interval '1 minute', NULL, 2),
  (63, 'fixture-missing', 'provider', NULL, NULL, 1);

GRANT SELECT ON plow_read.overview_snapshots, plow_read.latest_overview, plow_read.overview_operations,
  plow_read.overview_active_threads, plow_read.overview_thread_phases TO plow_reader;

CREATE TABLE plow_read.thread_metadata (
  thread_key text, observed_at timestamptz, title text
);
INSERT INTO plow_read.thread_metadata
SELECT thread_key, observed_at, nullif(btrim(title), '') FROM plow_read.overview_active_threads;

CREATE TABLE plow_read.critical_path_summary (cutoff_ms bigint, published_at timestamptz, partial boolean, ci_partial boolean);
CREATE TABLE plow_read.spend_latest (cutoff_ms bigint, published_at timestamptz, partial boolean);
INSERT INTO plow_read.critical_path_summary
SELECT cutoff_ms, published_at, false, true FROM plow_read.overview_snapshots WHERE snapshot_id = 63;
INSERT INTO plow_read.spend_latest
SELECT cutoff_ms, published_at, false FROM plow_read.overview_snapshots WHERE snapshot_id = 63;
GRANT SELECT ON plow_read.thread_metadata, plow_read.critical_path_summary, plow_read.spend_latest TO plow_reader;

CREATE TABLE plow_read.thread_trace_publication (
  window_start_ms bigint, cutoff_ms bigint, partial boolean, ci_partial boolean, unlinked_codex bigint, published_at timestamptz,
  diagnostics jsonb
);
CREATE TABLE plow_read.thread_trace_spans (
  thread_key text, id text, parent text, name text, source text, status text,
  start_ms bigint, end_ms bigint, tool_name text, classification text
);

INSERT INTO plow_read.thread_trace_publication (window_start_ms, cutoff_ms, partial, ci_partial, unlinked_codex, published_at)
SELECT cutoff_ms - 3600000, cutoff_ms - 100, false, false, 0, published_at
FROM plow_read.overview_snapshots WHERE snapshot_id = 63;

INSERT INTO plow_read.thread_trace_spans
SELECT 'fixture-a', id, parent, name, source, status, cutoff_ms + start_delta, cutoff_ms + end_delta, tool, classification
FROM plow_read.thread_trace_publication CROSS JOIN (VALUES
  ('operation:clip', 'run:a', 'Command execution', 't3_history', '', -20, 40, 'cargo', 'Rust test'),
  ('operation:legacy', 'run:a', 'Command execution · Git inspection', 't3_history', '', -150, -50, 'git', ''),
  ('operation:plan', 'run:a', 'Command execution', 't3_history', '', -80, -20, '', ''),
  ('operation:plan/part/1', 'operation:plan', 'A generic display label', 'transform', 'estimated_parallel', -80, -20, 'rg', 'File inspection'),
  ('operation:plan/part/2', 'operation:plan', 'File inspection · estimated', 'transform', 'estimated_parallel', -80, -20, 'sed', ''),
  ('ci:fixture/job/1/step/2/part/1', 'ci:fixture/job/1/step/2', 'Rust lint · estimated', 'transform', 'estimated_sequential_even_split', -80, -20, 'cargo', 'Rust lint'),
  ('operation:empty', 'run:a', 'Command execution', 't3_history', '', -15, -10, '', ''),
  ('operation:outside', 'run:a', 'Command execution · Rust test', 't3_history', '', 2, 10, 'cargo', '')
) AS fixture(id,parent,name,source,status,start_delta,end_delta,tool,classification);

GRANT SELECT ON plow_read.thread_trace_publication, plow_read.thread_trace_spans TO plow_reader;

CREATE TABLE plow_read.thread_critical_path (
  thread_key text, classification text, start_ms bigint, end_ms bigint
);

INSERT INTO plow_read.thread_critical_path
SELECT thread_key, classification, cutoff_ms + start_delta, cutoff_ms + end_delta
FROM plow_read.thread_trace_publication CROSS JOIN (VALUES
  ('fixture-a', 'model_call', -360000, -240000),
  ('fixture-a', 'human_wait', -240000, -120000),
  ('fixture-a', 'unlabeled', -120000, -60000),
  ('fixture-b', 'model_call', -240000, -180000),
  ('fixture-b', 'command_execution', -180000, -120000),
  ('fixture-b', 'unlabeled', -120000, 0)
) AS fixture(thread_key, classification, start_delta, end_delta);

GRANT SELECT ON plow_read.thread_critical_path TO plow_reader;

CREATE TABLE plow_read.pr_cycle_time (
  day_utc timestamptz, merged_count bigint, p50_ms bigint, p90_ms bigint, p95_ms bigint, partial boolean, hours jsonb,
  cutoff timestamptz NOT NULL DEFAULT now()
);

INSERT INTO plow_read.pr_cycle_time (day_utc, merged_count, p50_ms, p90_ms, p95_ms, partial)
SELECT date_trunc('day', now(), 'UTC') - days * interval '24 hours', count, p50, p90, p95, true
FROM (VALUES
  (4, 20, 3000000, 5400000, 5700000),
  (3, 20, 3600000, 6480000, 6840000),
  (2, 0, NULL, NULL, NULL),
  (1, 1, 1800000, 1800000, 1800000)
) AS fixture(days, count, p50, p90, p95);

WITH hourly AS (
  SELECT day_utc, jsonb_agg(jsonb_build_object(
    'hourMs', (extract(epoch FROM day_utc) + hour * 3600)::bigint * 1000,
    'mergedCount', count, 'p50Ms', p50, 'p90Ms', p90, 'p95Ms', p95
  ) ORDER BY hour) AS hours
  FROM (VALUES
    (4, 23, 20, 3000000, 5400000, 5700000),
    (3, 0, 10, 3600000, 6480000, 6840000),
    (3, 1, 0, NULL, NULL, NULL),
    (3, 2, 10, 2400000, 4200000, 4800000)
  ) AS fixture(days, hour, count, p50, p90, p95)
  JOIN plow_read.pr_cycle_time ON day_utc = date_trunc('day', now(), 'UTC') - days * interval '24 hours'
  GROUP BY day_utc
)
UPDATE plow_read.pr_cycle_time AS cycle SET hours = hourly.hours
FROM hourly WHERE cycle.day_utc = hourly.day_utc;

GRANT SELECT ON plow_read.pr_cycle_time TO plow_reader;
