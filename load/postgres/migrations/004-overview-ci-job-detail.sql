CREATE OR REPLACE FUNCTION plow_load.publish_overview(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    input_version integer := (batch->>'version')::integer;
    input_cutoff bigint := (batch->>'cutoffMs')::bigint;
    input_digest bytea := sha256(convert_to(batch::text, 'UTF8'));
    share jsonb := batch->'workShare';
    stored plow_load.overview_snapshots;
BEGIN
    IF (input_version IS NULL OR input_version NOT IN (1, 2, 3))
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
