ALTER TABLE plow_load.thread_trace_threads
    ADD COLUMN file_reads jsonb CHECK (jsonb_typeof(file_reads) = 'array');

CREATE VIEW plow_read.thread_file_reads AS
SELECT thread.thread_key, read.run AS run_key, read.path, read.count AS read_count,
       read."from" AS read_start_ms, read."to" AS read_end_ms
FROM plow_load.thread_trace_threads AS thread
CROSS JOIN LATERAL jsonb_to_recordset(thread.file_reads)
    AS read(run text, path text, count bigint, "from" bigint, "to" bigint);

GRANT SELECT ON plow_read.thread_file_reads TO plow_dashboard;

ALTER FUNCTION plow_load.publish_thread_traces(jsonb) RENAME TO store_thread_traces_with_diagnostics;
REVOKE EXECUTE ON FUNCTION plow_load.store_thread_traces_with_diagnostics(jsonb) FROM plow_writer;

CREATE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, plow_load AS $$
DECLARE
    receipt jsonb;
BEGIN
    receipt := plow_load.store_thread_traces_with_diagnostics(batch);
    IF receipt->>'cutoffMs' = batch->>'cutoffMs' THEN
        UPDATE plow_load.thread_trace_threads AS thread
        SET file_reads = source.value->'fileReads'
        FROM jsonb_array_elements(batch->'threads') AS source(value)
        WHERE thread.thread_key = source.value->>'threadKey'
          AND thread.file_reads IS DISTINCT FROM source.value->'fileReads';
    END IF;
    RETURN receipt;
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_thread_traces(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_thread_traces(jsonb) TO plow_writer;
