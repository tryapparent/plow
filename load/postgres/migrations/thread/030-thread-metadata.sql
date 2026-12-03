CREATE TABLE plow_load.thread_metadata (
    thread_key text NOT NULL,
    observed_at timestamptz NOT NULL,
    title text,
    PRIMARY KEY (thread_key, observed_at)
);

INSERT INTO plow_load.thread_metadata
SELECT DISTINCT ON (thread_key, observed_at) thread_key, observed_at, nullif(btrim(title), '')
FROM plow_load.overview_active_threads
ORDER BY thread_key, observed_at, snapshot_id DESC;

CREATE INDEX ON plow_load.thread_metadata (observed_at DESC, thread_key);
CREATE INDEX ON plow_load.thread_metadata (thread_key, observed_at DESC) WHERE title IS NOT NULL;

CREATE VIEW plow_read.thread_metadata AS
SELECT thread_key, observed_at, title FROM plow_load.thread_metadata;

CREATE FUNCTION plow_load.publish_thread_metadata(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    INSERT INTO plow_load.thread_metadata (thread_key, observed_at, title)
    SELECT row."threadKey", to_timestamp(row."observedAtMs" / 1000.0), nullif(btrim(row.title), '')
    FROM jsonb_to_recordset(batch->'threads') AS row("threadKey" text, "observedAtMs" bigint, title text)
    ORDER BY row."threadKey", row."observedAtMs"
    ON CONFLICT (thread_key, observed_at) DO NOTHING;
    RETURN jsonb_build_object('cutoffMs', (batch->>'cutoffMs')::bigint);
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_thread_metadata(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_thread_metadata(jsonb) TO plow_writer;
GRANT SELECT ON plow_read.thread_metadata TO plow_reader;
