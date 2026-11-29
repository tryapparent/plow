CREATE TABLE plow_load.thread_trace_publication (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    window_start_ms bigint NOT NULL,
    cutoff_ms bigint NOT NULL CHECK (cutoff_ms > window_start_ms),
    partial boolean NOT NULL,
    ci_partial boolean NOT NULL,
    unlinked_codex bigint NOT NULL CHECK (unlinked_codex >= 0),
    digest text NOT NULL,
    published_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE plow_load.thread_trace_threads (
    thread_key text PRIMARY KEY,
    unknown bigint NOT NULL CHECK (unknown >= 0)
);

CREATE TABLE plow_load.thread_trace_spans (
    thread_key text NOT NULL REFERENCES plow_load.thread_trace_threads,
    id text NOT NULL,
    parent text NOT NULL,
    name text NOT NULL,
    source text NOT NULL,
    evidence_id text NOT NULL,
    status text NOT NULL,
    start_ms bigint NOT NULL CHECK (start_ms > 0),
    end_ms bigint NOT NULL CHECK (end_ms >= start_ms AND end_ms <= 9223372036853),
    url text NOT NULL,
    PRIMARY KEY (thread_key, id)
);

CREATE INDEX thread_trace_clock ON plow_load.thread_trace_spans (thread_key, start_ms);

CREATE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, plow_load AS $$
DECLARE
    input_cutoff bigint := (batch->>'cutoffMs')::bigint;
    input_from bigint := (batch->>'windowStartMs')::bigint;
    input_digest text := encode(sha256(convert_to(batch::text, 'UTF8')), 'hex');
    current_publication plow_load.thread_trace_publication%ROWTYPE;
BEGIN
    IF (batch->>'version')::int IS DISTINCT FROM 1 OR input_from IS NULL OR input_cutoff IS NULL
       OR input_from < 0 OR input_cutoff - input_from <> 172800000
       OR jsonb_typeof(batch->'threads') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid thread trace publication';
    END IF;

    LOCK TABLE plow_load.thread_trace_publication IN SHARE ROW EXCLUSIVE MODE;
    SELECT * INTO current_publication FROM plow_load.thread_trace_publication;

    IF NOT FOUND OR input_cutoff > current_publication.cutoff_ms THEN
        DELETE FROM plow_load.thread_trace_spans;
        DELETE FROM plow_load.thread_trace_threads;

        INSERT INTO plow_load.thread_trace_threads (thread_key, unknown)
        SELECT thread->>'threadKey', (thread->>'unknown')::bigint
        FROM jsonb_array_elements(batch->'threads') AS thread;

        INSERT INTO plow_load.thread_trace_spans
        SELECT thread->>'threadKey', span.id, span.parent, span.name, span.source, span."evidenceId",
               span.status, span.start, span."end", span.url
        FROM jsonb_array_elements(batch->'threads') AS thread
        CROSS JOIN LATERAL jsonb_to_recordset(thread->'spans') AS span(
            id text, parent text, name text, source text, "evidenceId" text,
            status text, start bigint, "end" bigint, url text
        );

        DELETE FROM plow_load.thread_trace_publication;
        INSERT INTO plow_load.thread_trace_publication (window_start_ms, cutoff_ms, partial, ci_partial, unlinked_codex, digest)
        VALUES (input_from, input_cutoff, (batch->>'partial')::boolean, (batch->>'ciPartial')::boolean,
            (batch->>'unlinkedCodex')::bigint, input_digest)
        RETURNING * INTO current_publication;
    ELSIF input_cutoff = current_publication.cutoff_ms AND input_digest <> current_publication.digest THEN
        RAISE EXCEPTION USING ERRCODE = '23505', MESSAGE = 'Thread trace payload conflicts at the same cutoff';
    END IF;

    RETURN jsonb_build_object('cutoffMs', current_publication.cutoff_ms, 'publishedAt', current_publication.published_at);
END
$$;

CREATE VIEW plow_read.thread_trace_publication AS
SELECT window_start_ms, cutoff_ms, partial, ci_partial, unlinked_codex, published_at
FROM plow_load.thread_trace_publication;

CREATE VIEW plow_read.thread_trace_threads AS SELECT thread_key, unknown FROM plow_load.thread_trace_threads;
CREATE VIEW plow_read.thread_trace_spans AS SELECT * FROM plow_load.thread_trace_spans;

REVOKE ALL ON FUNCTION plow_load.publish_thread_traces(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_thread_traces(jsonb) TO plow_writer;
GRANT SELECT ON plow_read.thread_trace_publication, plow_read.thread_trace_threads, plow_read.thread_trace_spans TO plow_reader;
