CREATE FUNCTION plow_load.read_thread_trace_receipt(request jsonb) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, plow_load AS $$
    SELECT coalesce((
        SELECT jsonb_build_object('cutoffMs', cutoff_ms, 'publishedAt', published_at)
        FROM plow_load.thread_trace_publication
        WHERE cutoff_ms >= (request->>'cutoffMs')::bigint
    ), 'null'::jsonb)
$$;

REVOKE ALL ON FUNCTION plow_load.read_thread_trace_receipt(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.read_thread_trace_receipt(jsonb) TO plow_writer;
