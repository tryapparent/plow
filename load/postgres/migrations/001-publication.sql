CREATE ROLE plow_writer NOLOGIN;
CREATE ROLE plow_reader NOLOGIN;
CREATE ROLE plow_ingest LOGIN IN ROLE plow_writer;
CREATE ROLE plow_dashboard LOGIN IN ROLE plow_reader;

CREATE SCHEMA plow_load;
CREATE SCHEMA plow_read;
REVOKE ALL ON SCHEMA plow_load, plow_read FROM PUBLIC;

CREATE TABLE plow_load.executions (
    source text NOT NULL CHECK (source <> ''),
    session_id text NOT NULL CHECK (session_id <> ''),
    invocation_id text NOT NULL CHECK (invocation_id <> ''),
    version integer NOT NULL CHECK (version > 0),
    cutoff_ms bigint NOT NULL CHECK (cutoff_ms >= 0),
    evidence jsonb NOT NULL,
    PRIMARY KEY (source, session_id, invocation_id)
);

CREATE TABLE plow_load.snapshots (
    snapshot_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    version integer NOT NULL CHECK (version > 0),
    window_start_ms bigint NOT NULL CHECK (window_start_ms >= 0),
    cutoff_ms bigint NOT NULL CHECK (cutoff_ms > window_start_ms),
    published_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    coverage jsonb NOT NULL CHECK (jsonb_typeof(coverage) = 'object'),
    active_thread_count bigint NOT NULL CHECK (active_thread_count >= 0),
    digest bytea NOT NULL,
    UNIQUE (cutoff_ms, version)
);

CREATE TABLE plow_load.rankings (
    snapshot_id bigint NOT NULL REFERENCES plow_load.snapshots,
    rank integer NOT NULL CHECK (rank > 0),
    category text NOT NULL,
    runtime_ms bigint NOT NULL CHECK (runtime_ms >= 0),
    execution_count bigint NOT NULL CHECK (execution_count >= 0),
    affected_thread_count bigint NOT NULL CHECK (affected_thread_count >= 0),
    PRIMARY KEY (snapshot_id, rank)
);

CREATE TABLE plow_load.invocations (
    snapshot_id bigint NOT NULL REFERENCES plow_load.snapshots,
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

CREATE OR REPLACE VIEW plow_read.snapshots AS
SELECT snapshot_id, version, window_start_ms, cutoff_ms, published_at, coverage, active_thread_count
FROM plow_load.snapshots;

CREATE OR REPLACE VIEW plow_read.latest_snapshot AS
SELECT * FROM plow_read.snapshots ORDER BY cutoff_ms DESC, version DESC LIMIT 1;

CREATE OR REPLACE VIEW plow_read.rankings AS
SELECT snapshot_id, rank, category, runtime_ms, execution_count, affected_thread_count
FROM plow_load.rankings;

CREATE OR REPLACE VIEW plow_read.invocations AS
SELECT snapshot_id, source, session_id, invocation_id, thread_id, start_ms, end_ms, duration_ms,
       category, evidence
FROM plow_load.invocations;

CREATE OR REPLACE FUNCTION plow_load.upsert_executions(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    input_version integer := (batch->>'version')::integer;
    input_cutoff bigint := (batch->>'cutoffMs')::bigint;
BEGIN
    IF input_version IS NULL OR input_version <= 0 OR input_cutoff IS NULL OR input_cutoff < 0
        OR jsonb_typeof(batch->'executions') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid execution write envelope';
    END IF;

    INSERT INTO plow_load.executions AS stored
        (source, session_id, invocation_id, version, cutoff_ms, evidence)
    SELECT row->>'source', row->>'sessionId', row->>'invocationId', input_version, input_cutoff, row
    FROM jsonb_array_elements(batch->'executions') AS row
    ORDER BY (row->>'source') COLLATE "C", (row->>'sessionId') COLLATE "C",
             (row->>'invocationId') COLLATE "C"
    ON CONFLICT (source, session_id, invocation_id) DO UPDATE
    SET cutoff_ms = EXCLUDED.cutoff_ms, version = EXCLUDED.version, evidence = EXCLUDED.evidence
    WHERE (stored.cutoff_ms, stored.version) < (EXCLUDED.cutoff_ms, EXCLUDED.version);

    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(batch->'executions') AS row
        JOIN plow_load.executions AS stored
          ON stored.source = row->>'source' AND stored.session_id = row->>'sessionId'
         AND stored.invocation_id = row->>'invocationId'
        WHERE (stored.cutoff_ms, stored.version) = (input_cutoff, input_version)
          AND stored.evidence IS DISTINCT FROM row
    ) THEN
        RAISE EXCEPTION USING ERRCODE = '23505', MESSAGE = 'Execution payload conflicts at the same cutoff and version';
    END IF;

    RETURN jsonb_build_object('version', input_version, 'cutoffMs', input_cutoff);
END
$$;

CREATE OR REPLACE FUNCTION plow_load.publish_snapshot(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    input_version integer := (batch->>'version')::integer;
    input_cutoff bigint := (batch->>'cutoffMs')::bigint;
    input_digest bytea := sha256(convert_to(batch::text, 'UTF8'));
    stored plow_load.snapshots;
BEGIN
    IF jsonb_typeof(batch->'rankings') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid ranking write envelope';
    END IF;

    INSERT INTO plow_load.snapshots AS snapshot
        (version, window_start_ms, cutoff_ms, coverage, active_thread_count, digest)
    VALUES (input_version, (batch->>'windowStartMs')::bigint, input_cutoff,
            batch->'coverage', (batch->'coverage'->>'activeThreadCount')::bigint, input_digest)
    ON CONFLICT (cutoff_ms, version) DO NOTHING
    RETURNING snapshot.* INTO stored;

    IF FOUND THEN
        PERFORM plow_load.upsert_executions(batch);

        INSERT INTO plow_load.rankings
        SELECT stored.snapshot_id, rank, category, "runtimeMs", "executionCount", "affectedThreadCount"
        FROM jsonb_to_recordset(batch->'rankings') AS rank_row(
            rank integer, category text, "runtimeMs" bigint, "executionCount" bigint,
            "affectedThreadCount" bigint
        );

        INSERT INTO plow_load.invocations
        SELECT stored.snapshot_id, row->>'source', row->>'sessionId', row->>'invocationId',
               row->>'threadId', (row->>'startMs')::bigint, (row->>'endMs')::bigint,
               (row->>'durationMs')::bigint, row->>'category', row
        FROM jsonb_array_elements(batch->'executions') AS row;

        UPDATE plow_load.snapshots SET published_at = clock_timestamp()
        WHERE snapshot_id = stored.snapshot_id RETURNING published_at INTO stored.published_at;
    ELSE
        SELECT * INTO STRICT stored FROM plow_load.snapshots
        WHERE cutoff_ms = input_cutoff AND version = input_version;

        IF stored.digest IS DISTINCT FROM input_digest THEN
            RAISE EXCEPTION USING ERRCODE = '23505', MESSAGE = 'Snapshot payload conflicts at the same cutoff and version';
        END IF;
    END IF;

    RETURN jsonb_build_object('snapshotId', stored.snapshot_id::text,
                              'publishedAt', to_char(stored.published_at AT TIME ZONE 'UTC',
                                                    'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'));
END
$$;

REVOKE ALL ON FUNCTION plow_load.upsert_executions(jsonb), plow_load.publish_snapshot(jsonb) FROM PUBLIC;
GRANT USAGE ON SCHEMA plow_load TO plow_writer;
GRANT EXECUTE ON FUNCTION plow_load.upsert_executions(jsonb), plow_load.publish_snapshot(jsonb) TO plow_writer;
GRANT USAGE ON SCHEMA plow_read TO plow_reader;
GRANT SELECT ON plow_read.snapshots, plow_read.latest_snapshot, plow_read.rankings, plow_read.invocations
TO plow_reader;
