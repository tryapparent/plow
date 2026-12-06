package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"net/url"

	"github.com/grafana/grafana-plugin-sdk-go/backend"
	_ "github.com/lib/pq"
)

func openPostgres(host, database, user, mode, password string) (*sql.DB, error) {
	if host == "" || database == "" || user == "" || mode == "" || password == "" {
		return nil, errors.New("Configure the PostgreSQL thread trace reader")
	}

	params := url.Values{"sslmode": {mode}, "connect_timeout": {"4"}, "dbname": {database}}
	endpoint := url.URL{Scheme: "postgres", Host: host, User: url.UserPassword(user, password), RawQuery: params.Encode()}
	db, err := sql.Open("postgres", endpoint.String())
	if err != nil {
		return nil, errors.New("Invalid PostgreSQL thread trace settings")
	}
	db.SetMaxOpenConns(2)
	db.SetMaxIdleConns(1)
	return db, nil
}

func (ds *datasource) loadThreadTrace(ctx context.Context, window backend.TimeRange, thread, run string) (threadTrace, *backend.DataResponse) {
	const query = `
WITH RECURSIVE candidates AS NOT MATERIALIZED (
    SELECT * FROM plow_read.thread_trace_spans
    WHERE thread_key = $1
), owned(id) AS (
    SELECT id FROM candidates
    WHERE $4 <> '' AND id = $4 AND id LIKE 'run:%'
      AND source IN ('t3_history', 'codex_history') AND parent = ''
    UNION
    SELECT child.id FROM candidates child JOIN owned parent ON child.parent = parent.id
), waterfall AS NOT MATERIALIZED (
    SELECT * FROM candidates
    WHERE ($4 = '' OR id IN (SELECT id FROM owned))
      AND (source NOT IN ('t3_history', 'transform') OR id NOT LIKE 'operation:%')
), visible(id) AS (
    (SELECT id FROM waterfall
     WHERE start_ms <= $3 AND end_ms >= $2
     LIMIT 1001)
    UNION
    SELECT span.parent
    FROM visible
    JOIN waterfall AS span ON span.id = visible.id
    JOIN waterfall AS parent ON parent.id = span.parent
)
SELECT publication.window_start_ms, publication.cutoff_ms, publication.partial, publication.ci_partial,
       coalesce(thread.unknown, 0), publication.published_at, to_jsonb(publication)->>'diagnostics',
       coalesce((SELECT jsonb_agg(to_jsonb(span)) FROM (
           SELECT source_span.id, parent, name, source, evidence_id AS "evidenceId", status, start_ms AS start, end_ms AS "end", url,
                  coalesce(to_jsonb(source_span)->>'tool_name', '') AS "toolName",
                  coalesce(to_jsonb(source_span)->>'tool_input', '') AS "toolInput",
                  coalesce(to_jsonb(source_span)->>'classification', '') AS classification,
                  coalesce(to_jsonb(source_span)->>'activity_classification', '') AS "activityClassification"
           FROM visible
           JOIN waterfall AS source_span ON source_span.id = visible.id
           LIMIT 1001
       ) AS span), '[]'::jsonb)
FROM plow_read.thread_trace_publication AS publication
LEFT JOIN plow_read.thread_trace_threads AS thread ON thread.thread_key = $1`

	readCtx, cancel := context.WithTimeout(ctx, ioTimeout)
	defer cancel()

	var report threadTrace
	var spans []byte
	report.RunKey = run
	err := ds.db.QueryRowContext(readCtx, query, thread, window.From.UnixMilli(), window.To.UnixMilli(), run).
		Scan(&report.WindowStart, &report.Cutoff, &report.Partial, &report.CIPartial, &report.Unknown, &report.Published, &report.Diagnostics, &spans)
	if errors.Is(err, sql.ErrNoRows) {
		return report, nil
	}
	if err != nil {
		return threadTrace{}, policyFailure(backend.StatusBadGateway, "PostgreSQL thread trace publication is unavailable")
	}
	if err := json.Unmarshal(spans, &report.Spans); err != nil {
		return threadTrace{}, policyFailure(backend.StatusInternal, "Could not decode the published thread trace")
	}
	return report, nil
}

func policyFailure(status backend.Status, message string) *backend.DataResponse {
	response := backend.ErrDataResponseWithSource(status, backend.ErrorSourcePlugin, message)
	return &response
}
