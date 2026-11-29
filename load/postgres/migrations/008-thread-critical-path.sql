CREATE TABLE plow_load.thread_critical_path (
    thread_key text NOT NULL REFERENCES plow_load.thread_trace_threads ON DELETE CASCADE,
    classification text NOT NULL CHECK (octet_length(classification) BETWEEN 1 AND 128),
    start_ms bigint NOT NULL CHECK (start_ms > 0),
    end_ms bigint NOT NULL CHECK (end_ms > start_ms),
    PRIMARY KEY (thread_key, start_ms)
);

CREATE INDEX thread_critical_path_end ON plow_load.thread_critical_path (end_ms);

CREATE VIEW plow_read.thread_critical_path AS
SELECT thread_key, classification, start_ms, end_ms FROM plow_load.thread_critical_path;

GRANT SELECT ON plow_read.thread_critical_path TO plow_reader;

CREATE OR REPLACE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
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

        INSERT INTO plow_load.thread_trace_spans (
            thread_key, id, parent, name, source, evidence_id, status, start_ms, end_ms, url, tool_name, tool_input, classification
        )
        SELECT thread->>'threadKey', span.id, span.parent, span.name, span.source, span."evidenceId",
               span.status, span.start, span."end", span.url,
               CASE WHEN span."toolName" IS NULL THEN ''
                    WHEN jsonb_typeof(span."toolName") = 'string' THEN span."toolName" #>> '{}' END,
               CASE WHEN span."toolInput" IS NULL THEN ''
                    WHEN jsonb_typeof(span."toolInput") = 'string' THEN span."toolInput" #>> '{}' END,
               CASE WHEN span.classification IS NULL THEN ''
                    WHEN jsonb_typeof(span.classification) = 'string' THEN span.classification #>> '{}' END
        FROM jsonb_array_elements(batch->'threads') AS thread
        CROSS JOIN LATERAL jsonb_to_recordset(thread->'spans') AS span(
            id text, parent text, name text, source text, "evidenceId" text,
            status text, start bigint, "end" bigint, url text, "toolName" jsonb, "toolInput" jsonb, classification jsonb
        );

        INSERT INTO plow_load.thread_critical_path (thread_key, classification, start_ms, end_ms)
        SELECT thread->>'threadKey', section.classification, section.start, section."end"
        FROM jsonb_array_elements(batch->'threads') AS thread
        CROSS JOIN LATERAL jsonb_to_recordset(thread->'criticalPath') AS section(
            classification text, start bigint, "end" bigint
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
