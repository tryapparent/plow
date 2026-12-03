ALTER TABLE plow_load.thread_trace_publication
    ADD COLUMN repository_revisits jsonb CHECK (jsonb_typeof(repository_revisits) = 'array');

CREATE VIEW plow_read.repository_file_revisit_publication AS
SELECT window_start_ms, cutoff_ms, partial, ci_partial, published_at,
       repository_revisits IS NOT NULL AS available
FROM plow_load.thread_trace_publication;

CREATE VIEW plow_read.repository_file_revisits AS
SELECT entry.repository, entry.path, entry.threads AS thread_count, entry.runs AS run_count,
       entry.rereads AS reread_count, entry."threadKey" AS thread_key, entry.run AS run_key,
       entry."from" AS read_start_ms, entry."to" AS read_end_ms
FROM plow_load.thread_trace_publication AS publication
CROSS JOIN LATERAL jsonb_to_recordset(publication.repository_revisits)
    AS entry(repository text, path text, threads bigint, runs bigint, rereads bigint,
           "threadKey" text, run text, "from" bigint, "to" bigint);

GRANT SELECT ON plow_read.repository_file_revisit_publication, plow_read.repository_file_revisits TO plow_dashboard;

ALTER FUNCTION plow_load.publish_thread_traces(jsonb) RENAME TO store_thread_traces_with_file_reads;
REVOKE EXECUTE ON FUNCTION plow_load.store_thread_traces_with_file_reads(jsonb) FROM plow_writer;

CREATE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, plow_load AS $$
DECLARE
    receipt jsonb;
BEGIN
    receipt := plow_load.store_thread_traces_with_file_reads(batch);
    UPDATE plow_load.thread_trace_publication
    SET repository_revisits = batch->'repositoryRevisits'
    WHERE cutoff_ms = (batch->>'cutoffMs')::bigint
      AND repository_revisits IS DISTINCT FROM batch->'repositoryRevisits';
    RETURN receipt;
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_thread_traces(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_thread_traces(jsonb) TO plow_writer;
