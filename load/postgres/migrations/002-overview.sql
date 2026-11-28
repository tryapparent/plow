CREATE TABLE plow_load.overview_snapshots (
    snapshot_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    version integer NOT NULL CHECK (version > 0),
    window_start_ms bigint NOT NULL CHECK (window_start_ms >= 0),
    cutoff_ms bigint NOT NULL CHECK (cutoff_ms > window_start_ms),
    published_at timestamptz NOT NULL,
    coverage jsonb NOT NULL CHECK (jsonb_typeof(coverage) = 'object'),
    work_share_ratio numeric CHECK (work_share_ratio BETWEEN 0 AND 1),
    measured_thread_count bigint NOT NULL CHECK (measured_thread_count >= 0),
    denominator_ms bigint CHECK (denominator_ms >= 0),
    measured_ms bigint CHECK (measured_ms >= 0),
    gap_ms bigint CHECK (gap_ms >= 0),
    digest bytea NOT NULL,
    UNIQUE (cutoff_ms, version)
);

CREATE TABLE plow_load.overview_work_share (
    snapshot_id bigint NOT NULL REFERENCES plow_load.overview_snapshots,
    bucket text NOT NULL,
    runtime_ms bigint CHECK (runtime_ms >= 0),
    PRIMARY KEY (snapshot_id, bucket)
);

CREATE TABLE plow_load.overview_operations (
    snapshot_id bigint NOT NULL REFERENCES plow_load.overview_snapshots,
    category text NOT NULL,
    operation text NOT NULL,
    runtime_ms bigint CHECK (runtime_ms >= 0),
    execution_count bigint CHECK (execution_count >= 0),
    PRIMARY KEY (snapshot_id, category, operation)
);

CREATE TABLE plow_load.overview_active_threads (
    snapshot_id bigint NOT NULL REFERENCES plow_load.overview_snapshots,
    thread_key text NOT NULL,
    title text,
    status text NOT NULL,
    observed_at timestamptz NOT NULL,
    PRIMARY KEY (snapshot_id, thread_key)
);

CREATE TABLE plow_load.overview_thread_phases (
    snapshot_id bigint NOT NULL,
    thread_key text NOT NULL,
    phase_index bigint NOT NULL,
    phase text NOT NULL,
    phase_start timestamptz,
    phase_end timestamptz,
    PRIMARY KEY (snapshot_id, thread_key, phase_index),
    FOREIGN KEY (snapshot_id, thread_key) REFERENCES plow_load.overview_active_threads
);

CREATE VIEW plow_read.overview_snapshots AS
SELECT snapshot_id, version, window_start_ms, cutoff_ms, published_at, coverage,
       denominator_ms, measured_ms, gap_ms, work_share_ratio, measured_thread_count
FROM plow_load.overview_snapshots;

CREATE VIEW plow_read.latest_overview AS
SELECT * FROM plow_read.overview_snapshots ORDER BY cutoff_ms DESC, version DESC LIMIT 1;

CREATE VIEW plow_read.overview_work_share AS SELECT * FROM plow_load.overview_work_share;
CREATE VIEW plow_read.overview_operations AS SELECT * FROM plow_load.overview_operations;
CREATE VIEW plow_read.overview_active_threads AS SELECT * FROM plow_load.overview_active_threads;
CREATE VIEW plow_read.overview_thread_phases AS SELECT * FROM plow_load.overview_thread_phases;

CREATE FUNCTION plow_load.timestamp_ms(ms bigint) RETURNS timestamptz
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog, pg_temp
RETURN to_timestamp(ms / 1000) + (ms % 1000) * interval '1 millisecond';

CREATE FUNCTION plow_load.publish_overview(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    input_version integer := (batch->>'version')::integer;
    input_cutoff bigint := (batch->>'cutoffMs')::bigint;
    input_digest bytea := sha256(convert_to(batch::text, 'UTF8'));
    share jsonb := batch->'workShare';
    stored plow_load.overview_snapshots;
BEGIN
    IF input_version IS DISTINCT FROM 1
       OR jsonb_typeof(share->'buckets') IS DISTINCT FROM 'array'
       OR jsonb_typeof(batch->'operations') IS DISTINCT FROM 'array'
       OR jsonb_typeof(batch->'activeThreads') IS DISTINCT FROM 'array'
       OR EXISTS (
           SELECT 1 FROM jsonb_array_elements(batch->'activeThreads') AS thread
           WHERE jsonb_typeof(thread->'phases') IS DISTINCT FROM 'array'
       ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid overview write envelope';
    END IF;

    INSERT INTO plow_load.overview_snapshots AS snapshot (
        version, window_start_ms, cutoff_ms, published_at, coverage,
        work_share_ratio, measured_thread_count, denominator_ms, measured_ms, gap_ms, digest
    )
    VALUES (
        input_version, (batch->>'windowStartMs')::bigint, input_cutoff, clock_timestamp(), batch->'coverage',
        (share->>'ratio')::numeric, (share->>'measuredThreadCount')::bigint,
        (share->>'denominatorMs')::bigint, (share->>'measuredMs')::bigint, (share->>'gapMs')::bigint, input_digest
    )
    ON CONFLICT (cutoff_ms, version) DO NOTHING
    RETURNING snapshot.* INTO stored;

    IF FOUND THEN
        INSERT INTO plow_load.overview_work_share
        SELECT stored.snapshot_id, bucket, "runtimeMs"
        FROM jsonb_to_recordset(share->'buckets') AS work(bucket text, "runtimeMs" bigint);

        INSERT INTO plow_load.overview_operations
        SELECT stored.snapshot_id, category, operation, "runtimeMs", "executionCount"
        FROM jsonb_to_recordset(batch->'operations') AS ops(
            category text, operation text, "runtimeMs" bigint, "executionCount" bigint
        );

        INSERT INTO plow_load.overview_active_threads
        SELECT stored.snapshot_id, "threadKey", title, status, plow_load.timestamp_ms("observedAtMs")
        FROM jsonb_to_recordset(batch->'activeThreads') AS threads(
            "threadKey" text, title text, status text, "observedAtMs" bigint
        );

        INSERT INTO plow_load.overview_thread_phases
        SELECT stored.snapshot_id, thread->>'threadKey', item.ordinality, item.phase->>'phase',
               plow_load.timestamp_ms((item.phase->>'startMs')::bigint),
               plow_load.timestamp_ms((item.phase->>'endMs')::bigint)
        FROM jsonb_array_elements(batch->'activeThreads') AS thread
        CROSS JOIN LATERAL jsonb_array_elements(thread->'phases') WITH ORDINALITY AS item(phase, ordinality);

        UPDATE plow_load.overview_snapshots SET published_at = clock_timestamp()
        WHERE snapshot_id = stored.snapshot_id RETURNING published_at INTO stored.published_at;
    ELSE
        SELECT * INTO STRICT stored FROM plow_load.overview_snapshots
        WHERE cutoff_ms = input_cutoff AND version = input_version;

        IF stored.digest IS DISTINCT FROM input_digest THEN
            RAISE EXCEPTION USING ERRCODE = '23505', MESSAGE = 'Overview payload conflicts at the same cutoff and version';
        END IF;
    END IF;

    RETURN jsonb_build_object('snapshotId', stored.snapshot_id::text,
                              'publishedAt', to_char(stored.published_at AT TIME ZONE 'UTC',
                                                    'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'));
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_overview(jsonb), plow_load.timestamp_ms(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_overview(jsonb) TO plow_writer;
GRANT SELECT ON plow_read.overview_snapshots, plow_read.latest_overview, plow_read.overview_work_share,
                plow_read.overview_operations, plow_read.overview_active_threads, plow_read.overview_thread_phases
TO plow_reader;
