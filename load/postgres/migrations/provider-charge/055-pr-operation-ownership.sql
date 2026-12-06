-- The trace worker keeps the collector's bounded PR input projection on the
-- paired Codex span. Join only that span's existing charge and path receipts.
CREATE FUNCTION plow_read.pr_operation_ownership(
    repository text, from_ms bigint, to_ms bigint
) RETURNS TABLE (
    thread_key text, span_id text, operation text, ownership text, pr_targets text[], has_unscoped_work boolean,
    started_ms bigint, ended_ms bigint, credited_ms bigint, estimated_usd_nano bigint,
    charge_receipts jsonb, trace_cutoff_ms bigint, spend_cutoff_ms bigint
)
LANGUAGE sql STABLE SECURITY INVOKER SET jit = off AS $$
WITH targets AS MATERIALIZED (
    SELECT t.thread_key, t.id, t.name, t.start_ms, t.end_ms,
           CASE WHEN starts_with(t.tool_input, 'PR target: ') THEN 'direct'
                WHEN starts_with(t.tool_input, 'PR target and other work: ') THEN 'mixed'
                ELSE 'shared' END AS ownership,
           string_to_array(split_part(split_part(t.tool_input, E'\n', 1), ': ', 2), ',') AS prs,
           split_part(t.tool_input, ': ', 1) IN ('PR target and other work', 'Shared PR targets and other work') AS unscoped
    FROM plow_read.thread_trace_spans t
    WHERE t.source = 'codex_history' AND t.tool_name IN ('exec', 'functions.exec')
      AND t.start_ms < to_ms AND t.end_ms > from_ms
      AND to_ms > from_ms AND from_ms >= 0 AND to_ms::numeric - from_ms <= 172800000
      AND split_part(t.tool_input, ': ', 1) IN ('PR target', 'Shared PR targets', 'PR target and other work', 'Shared PR targets and other work')
), selected AS MATERIALIZED (
    SELECT t.* FROM targets t
    WHERE EXISTS (SELECT FROM unnest(t.prs) AS pr WHERE starts_with(pr, lower(repository) || '#'))
), charges AS MATERIALIZED (
    SELECT DISTINCT s.thread_key, s.span_id, s.session_id, s.event_id, s.timestamp_ms,
           s.attribution_ms, s.estimated_usd_nano
    FROM plow_read.span_operation_spend s
    JOIN selected t ON (s.thread_key, s.span_id) = (t.thread_key, t.id)
    WHERE s.estimated_usd_nano > 0 AND s.attribution_ms >= from_ms AND s.attribution_ms < to_ms
), receipts AS (
    SELECT c.thread_key, c.span_id, sum(c.estimated_usd_nano)::bigint AS nanos,
           jsonb_agg(jsonb_build_object('sessionId',c.session_id,'eventId',c.event_id,
             'timestampMs',c.timestamp_ms,'attributionMs',c.attribution_ms,'estimatedUsdNano',c.estimated_usd_nano)
             ORDER BY c.attribution_ms,c.session_id,c.event_id,c.timestamp_ms) AS evidence
    FROM charges c GROUP BY c.thread_key, c.span_id
)
SELECT t.thread_key, t.id, t.name, t.ownership, t.prs, t.unscoped, t.start_ms, t.end_ms,
       credited.amount, r.nanos, coalesce(r.evidence, '[]'::jsonb),
       (SELECT cutoff_ms FROM plow_read.thread_trace_publication),
       (SELECT cutoff_ms FROM plow_read.operation_spend_publication)
FROM selected t
LEFT JOIN receipts r ON (r.thread_key, r.span_id) = (t.thread_key, t.id)
LEFT JOIN LATERAL (
    SELECT sum(least(p.end_ms,to_ms) - greatest(p.start_ms,from_ms))::bigint AS amount
    FROM plow_read.span_operation_time p
    WHERE (p.thread_key, p.span_id) = (t.thread_key,t.id) AND NOT p.estimated
      AND p.start_ms < to_ms AND p.end_ms > from_ms
) credited ON true
$$;

REVOKE EXECUTE ON FUNCTION plow_read.pr_operation_ownership(text,bigint,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION plow_read.pr_operation_ownership(text,bigint,bigint) TO plow_reader;
