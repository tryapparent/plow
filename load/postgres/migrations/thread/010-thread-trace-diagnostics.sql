ALTER TABLE plow_load.thread_trace_publication ADD COLUMN diagnostics jsonb;

CREATE OR REPLACE VIEW plow_read.thread_trace_publication AS
SELECT window_start_ms, cutoff_ms, partial, ci_partial, unlinked_codex, published_at, diagnostics
FROM plow_load.thread_trace_publication;

ALTER FUNCTION plow_load.publish_thread_traces(jsonb) RENAME TO store_thread_traces;
REVOKE EXECUTE ON FUNCTION plow_load.store_thread_traces(jsonb) FROM plow_writer;

CREATE FUNCTION plow_load.publish_thread_traces(batch jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, plow_load AS $$
DECLARE
    diagnostic jsonb := nullif(batch->'diagnostics', 'null');
    input_cutoff bigint := (batch->>'cutoffMs')::bigint;
    receipt jsonb;
BEGIN
    IF diagnostic IS NOT NULL THEN
        IF jsonb_typeof(diagnostic) IS DISTINCT FROM 'object'
           OR jsonb_typeof(diagnostic->'inputAvailable') IS DISTINCT FROM 'boolean'
           OR jsonb_typeof(diagnostic->'inputGaps') IS DISTINCT FROM 'array'
           OR coalesce(diagnostic->>'revisionConflicts', '') !~ '^[0-9]{1,15}$' THEN
            RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid trace diagnostics';
        END IF;
        IF diagnostic - ARRAY['inputAvailable', 'inputGaps', 'revisionConflicts'] <> '{}'::jsonb
           OR jsonb_typeof(diagnostic->'revisionConflicts') <> 'number'
           OR jsonb_array_length(diagnostic->'inputGaps') > 1600
           OR EXISTS (
               SELECT FROM jsonb_array_elements(diagnostic->'inputGaps') AS gap
               WHERE jsonb_typeof(gap) <> 'object'
                  OR gap - ARRAY['source', 'reason', 'fromMs', 'toMs'] <> '{}'::jsonb
                  OR coalesce(gap->>'source', '') NOT IN ('t3_activity', 't3_commands', 't3_ci_links', 'github_actions', 'codex_calls')
                  OR coalesce(gap->>'reason', '') NOT IN ('loki_warning', 'invalid_loki_entry', 'timestamp_limit', 'scan_budget', 'invalid_record', 'syntax_budget')
                  OR CASE WHEN jsonb_typeof(gap->'fromMs') = 'number' AND jsonb_typeof(gap->'toMs') = 'number'
                             AND gap->>'fromMs' ~ '^[0-9]{1,13}$' AND gap->>'toMs' ~ '^[0-9]{1,13}$'
                          THEN (gap->>'toMs')::bigint <= (gap->>'fromMs')::bigint
                            OR (gap->>'toMs')::bigint - (gap->>'fromMs')::bigint > 3600000
                            OR (gap->>'toMs')::bigint > input_cutoff
                          ELSE true END
           ) THEN
            RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid trace diagnostics';
        END IF;
    END IF;

    receipt := plow_load.store_thread_traces(batch);
    UPDATE plow_load.thread_trace_publication
    SET diagnostics = diagnostic
    WHERE cutoff_ms = input_cutoff AND diagnostics IS DISTINCT FROM diagnostic;
    RETURN receipt;
END
$$;

REVOKE ALL ON FUNCTION plow_load.publish_thread_traces(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_load.publish_thread_traces(jsonb) TO plow_writer;
