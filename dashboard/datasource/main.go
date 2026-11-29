package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"

	"github.com/grafana/grafana-plugin-sdk-go/backend"
	grafanads "github.com/grafana/grafana-plugin-sdk-go/backend/datasource"
	"github.com/grafana/grafana-plugin-sdk-go/backend/instancemgmt"
	"github.com/grafana/grafana-plugin-sdk-go/data"
)

const (
	pluginID              = "plow-agent-observability-datasource"
	runLimit              = 100
	eventLimit            = 2000
	maxQueries            = 8
	maxRange              = 7 * 24 * time.Hour
	queryTimeout          = 12 * time.Second
	ioTimeout             = 4 * time.Second
	activityCacheTTL      = 5 * time.Second
	activityPolicyTimeout = 8 * time.Second
	fileReadSource        = "t3_file_actions"
)

var (
	identifier = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$`)
	historyID  = regexp.MustCompile(`^[A-Za-z0-9](?:[A-Za-z0-9:_-]|%[0-9A-Fa-f]{2})*$`)
	tenantID   = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$`)
	minTime    = time.Unix(0, 0)
	maxTime    = time.Unix(0, 1<<63-2)
)

type datasource struct {
	loki            lokiClient
	tempo           *url.URL
	tempoIngest     *url.URL
	threadTraceGate chan struct{}
	policy          string
	activityCache   activityCache
	summaries       *activitySummaries
}

func newDatasource(_ context.Context, settings backend.DataSourceInstanceSettings) (instancemgmt.Instance, error) {
	var config struct {
		LokiURL        string `json:"lokiUrl"`
		LokiTenant     string `json:"lokiTenant"`
		TempoURL       string `json:"tempoUrl"`
		TempoIngestURL string `json:"tempoIngestUrl"`
	}
	if err := json.Unmarshal(settings.JSONData, &config); err != nil {
		return nil, errors.New("Invalid Plow datasource settings")
	}

	endpoint, err := url.Parse(config.LokiURL)
	if err != nil || (endpoint.Scheme != "http" && endpoint.Scheme != "https") || endpoint.Hostname() == "" ||
		endpoint.User != nil || endpoint.RawQuery != "" || endpoint.ForceQuery || endpoint.Fragment != "" {
		return nil, errors.New("Configure lokiUrl as an HTTP or HTTPS base URL")
	}
	if !tenantID.MatchString(config.LokiTenant) {
		return nil, errors.New("Configure lokiTenant as a single tenant ID")
	}
	var tempo *url.URL
	if config.TempoURL != "" {
		tempo, err = url.Parse(config.TempoURL)
		if err != nil || (tempo.Scheme != "http" && tempo.Scheme != "https") || tempo.Hostname() == "" ||
			tempo.User != nil || tempo.RawQuery != "" || tempo.ForceQuery || tempo.Fragment != "" {
			return nil, errors.New("Configure tempoUrl as an HTTP or HTTPS base URL")
		}
		tempo = tempo.JoinPath("api", "search")
	}
	var tempoIngest *url.URL
	if config.TempoIngestURL != "" {
		tempoIngest, err = url.Parse(config.TempoIngestURL)
		if err != nil || (tempoIngest.Scheme != "http" && tempoIngest.Scheme != "https") || tempoIngest.Hostname() == "" ||
			tempoIngest.User != nil || tempoIngest.RawQuery != "" || tempoIngest.ForceQuery || tempoIngest.Fragment != "" {
			return nil, errors.New("Configure tempoIngestUrl as an HTTP or HTTPS base URL")
		}
		tempoIngest = tempoIngest.JoinPath("v1", "traces")
	}
	token := settings.DecryptedSecureJSONData["lokiBearerToken"]
	if len(token) > 4096 || strings.ContainsAny(token, "\r\n") {
		return nil, errors.New("Invalid Loki bearer token setting")
	}
	policy := os.Getenv("PLOW_POLICY_COMMAND")
	if !filepath.IsAbs(policy) {
		return nil, errors.New("Set PLOW_POLICY_COMMAND to an absolute executable path")
	}

	ds := &datasource{
		loki: lokiClient{
			endpoint: endpoint.JoinPath("loki", "api", "v1", "query_range"),
			tenant:   config.LokiTenant,
			token:    token,
			http: &http.Client{
				Timeout: ioTimeout,
				CheckRedirect: func(_ *http.Request, _ []*http.Request) error {
					return http.ErrUseLastResponse
				},
			},
		},
		tempo:           tempo,
		tempoIngest:     tempoIngest,
		threadTraceGate: make(chan struct{}, 1),
		policy:          policy,
		activityCache:   activityCache{gate: make(chan struct{}, 1)},
	}
	if os.Getenv("PLOW_ACTIVITY_SUMMARIES") == "1" {
		client := ds.loki
		client.tenant = "plow-activity"
		if token, ok := settings.DecryptedSecureJSONData["activitySummaryBearerToken"]; ok {
			if len(token) > 4096 || strings.ContainsAny(token, "\r\n") {
				return nil, errors.New("Invalid Activity summary bearer token setting")
			}
			client.token = token
		}
		ds.summaries = &activitySummaries{
			loki:  client,
			gate:  make(chan struct{}, 1),
			cache: make(map[string]activitySummaryCache),
		}
	}
	return ds, nil
}

func (ds *datasource) QueryData(ctx context.Context, req *backend.QueryDataRequest) (*backend.QueryDataResponse, error) {
	if len(req.Queries) > maxQueries {
		return nil, errors.New("Plow accepts at most 8 queries per request")
	}
	ctx, cancel := context.WithTimeout(ctx, queryTimeout)
	defer cancel()
	response := backend.NewQueryDataResponse()
	for _, query := range req.Queries {
		response.Responses[query.RefID] = ds.query(ctx, query)
	}
	return response, nil
}

func (ds *datasource) query(ctx context.Context, query backend.DataQuery) backend.DataResponse {
	var model struct {
		RunID        string `json:"runId"`
		History      string `json:"history"`
		Trace        bool   `json:"trace"`
		View         string `json:"view"`
		ActivityView string `json:"activityView"`
		Range        string `json:"range"`
		Operation    string `json:"operation"`
		ThreadID     string `json:"threadId"`
	}
	if len(query.JSON) > 8<<10 || json.Unmarshal(query.JSON, &model) != nil {
		return backend.ErrDataResponse(backend.StatusBadRequest, "Invalid Plow query")
	}
	validID := identifier.MatchString(model.RunID)
	if model.History == "1" {
		validID = len(model.RunID) <= 512 && historyID.MatchString(model.RunID)
	}
	if model.ActivityView == "" && model.View != "fileReads" && model.View != "threadTrace" && !validID {
		return backend.ErrDataResponse(backend.StatusBadRequest, "Enter a valid run ID")
	}

	window := query.TimeRange
	if window.From.Before(minTime) || window.To.After(maxTime) || !window.To.After(window.From) || window.To.Sub(window.From) > maxRange {
		return backend.ErrDataResponse(backend.StatusBadRequest, "Select a valid time range of at most 7 days")
	}

	if model.View == "threadTrace" {
		return ds.threadDetail(ctx, window, model.ThreadID)
	}
	if model.View == "fileReads" {
		return ds.fileReads(ctx, window)
	}
	if model.ActivityView != "" {
		return ds.activity(ctx, window.To, model.ActivityView, model.Range, model.Operation)
	}
	if model.Trace {
		return ds.runTrace(ctx, window, model.RunID, model.History == "1")
	}

	var run runRecord
	var failure *backend.DataResponse
	history := model.History == "1"
	if history {
		var gap string
		run, gap, failure = ds.readHistoryRun(ctx, window, model.RunID, "lookup")
		if gap != "" {
			return renderUnavailable(model.RunID, gap)
		}
	} else {
		run, failure = ds.loki.readRun(ctx, window, model.RunID)
	}
	if failure != nil {
		return *failure
	}
	events, gaps, failure := ds.loki.readEvents(ctx, window, run.SessionID)
	if failure != nil {
		return *failure
	}
	if time.UnixMilli(*run.StartedMS).Before(window.From) || time.UnixMilli(*run.CompletedMS).After(window.To) {
		gaps = append(gaps, "Selected time range excludes part of the run")
	}

	output, failure := executePolicy(ctx, ds.policy, policyInput{Run: run, Events: events, History: history})
	if failure != nil {
		return *failure
	}
	if gap := historyGap(output.Coverage.Gap); gap != "" {
		gaps = append(gaps, gap)
	}
	return render(output, gaps)
}

type fileReadReport struct {
	Files []struct {
		File            string
		Reads, Sessions int64
	}
	Coverage *struct {
		Successful, UnknownActions, Unsuccessful, Unconfirmed, Conflicts int64
	}
	Invalid int64
	Partial bool
}

func lokiLineLimit(source string) int {
	switch source {
	case fileReadSource:
		return 256 << 10
	case activitySummarySource:
		return summaryLineBytes
	default:
		return maxLineBytes
	}
}

func (ds *datasource) fileReads(ctx context.Context, window backend.TimeRange) backend.DataResponse {
	readContext, cancel := context.WithTimeout(ctx, activityReadTimeout)
	defer cancel()
	pages := 31
	rows := ds.loki.readActivityShard(readContext, activityRead{window: window, source: fileReadSource}, activitySplitDepth, activityShardBytes, &pages)
	if rows.failure != nil {
		return *rows.failure
	}
	if ctx.Err() != nil {
		return *lokiTransportFailure(ctx.Err())
	}
	raw, failure := runPolicy(ctx, ds.policy, map[string]any{
		"view": "fileReads", "from": window.From.UnixMilli(), "to": window.To.UnixMilli(),
		"records": append([]string{}, rows.lines...), "partial": rows.gaps != 0,
	})
	if failure != nil {
		return *failure
	}
	var report fileReadReport
	if json.Unmarshal(raw, &report) != nil || report.Files == nil || report.Coverage == nil {
		return *policyFailure(backend.StatusInternal, "Invalid file-read ranking")
	}
	frame := data.NewFrame("Most-read files",
		data.NewField("File", nil, []string{}),
		data.NewField("Reads", nil, []int64{}),
		data.NewField("Sessions", nil, []int64{}))
	for _, row := range report.Files {
		frame.AppendRow(row.File, row.Reads, row.Sessions)
	}
	stats := report.Coverage
	notice := data.Notice{Severity: data.NoticeSeverityInfo, Inspect: data.InspectTypeData}
	switch {
	case report.Partial || report.Invalid != 0 || stats.Conflicts != 0:
		notice.Severity = data.NoticeSeverityWarning
		notice.Text = "Some command evidence could not be counted. Try a narrower time range or check collection. "
	case len(rows.lines) == 0:
		notice.Text = "No T3 command evidence in this range. Check local provider-log collection or widen the time range."
	case len(report.Files) == 0:
		notice.Text = "No parsed file reads on successful commands in this range. "
	}
	if len(rows.lines) != 0 {
		notice.Text += fmt.Sprintf("Successful commands: %d. With unknown actions: %d. Unsuccessful: %d. Completion unconfirmed: %d.",
			stats.Successful, stats.UnknownActions, stats.Unsuccessful, stats.Unconfirmed)
	}
	frame.Meta = &data.FrameMeta{Notices: []data.Notice{notice}}
	return backend.DataResponse{Frames: data.Frames{frame}}
}

func (ds *datasource) CheckHealth(ctx context.Context, _ *backend.CheckHealthRequest) (*backend.CheckHealthResult, error) {
	info, err := os.Stat(ds.policy)
	if err != nil || !info.Mode().IsRegular() || info.Mode().Perm()&0111 == 0 {
		return &backend.CheckHealthResult{Status: backend.HealthStatusError, Message: "Configured policy executable is unavailable"}, nil
	}
	now := time.Now()
	_, _, failure := ds.loki.read(ctx, backend.TimeRange{From: now.Add(-time.Minute), To: now}, t3Selector, "t3", 1)
	if failure != nil {
		return &backend.CheckHealthResult{Status: backend.HealthStatusError, Message: failure.Error.Error()}, nil
	}
	return &backend.CheckHealthResult{Status: backend.HealthStatusOk, Message: "Loki is reachable and the policy executable exists"}, nil
}

func main() {
	if buildMode == "activity-refresh" {
		if err := runActivityRefresh(os.Args[1:]); err != nil {
			log.Fatal(err)
		}
		return
	}
	if err := grafanads.Manage(pluginID, newDatasource, grafanads.ManageOpts{}); err != nil {
		log.Fatal(err)
	}
}

type activityKey struct {
	cutoff    time.Time
	period    string
	operation string
}

type activityCache struct {
	gate    chan struct{}
	key     activityKey
	expires time.Time
	report  activityOutput
	failure *backend.DataResponse
}

func (ds *datasource) activity(ctx context.Context, cutoff time.Time, view, period, operation string) backend.DataResponse {
	if period != "24h" && period != "7d" || len(operation) > 128 {
		return backend.ErrDataResponse(backend.StatusBadRequest, "Select Last 24h or Last 7 days")
	}
	switch view {
	case "breakdown", "share", "coverage", "findings":
		if ds.summaries != nil {
			return ds.activitySummary(ctx, cutoff, view, period)
		}
	case "timeline", "ci", "runs":
	default:
		return backend.ErrDataResponse(backend.StatusBadRequest, "Unknown Activity view")
	}

	report, failure := ds.activityReport(ctx, activityKey{cutoff.UTC(), period, operation})
	if failure != nil {
		return *failure
	}
	frames := renderActivity(report, view)
	if len(report.notices) != 0 {
		for _, frame := range frames {
			frame.Meta = &data.FrameMeta{Notices: report.notices}
		}
	}
	return backend.DataResponse{Frames: frames}
}

func (ds *datasource) activityReport(ctx context.Context, key activityKey) (activityOutput, *backend.DataResponse) {
	cache := &ds.activityCache
	select {
	case cache.gate <- struct{}{}:
		defer func() { <-cache.gate }()
	case <-ctx.Done():
		return activityOutput{}, lokiTransportFailure(ctx.Err())
	}
	if key == cache.key && time.Now().Before(cache.expires) {
		return cache.report, cache.failure
	}
	report, failure := ds.loadActivityReport(ctx, key)
	if ctx.Err() == nil {
		cache.key, cache.report, cache.failure = key, report, failure
		cache.expires = time.Now().Add(activityCacheTTL)
	}
	return report, failure
}

func (ds *datasource) loadActivityReport(ctx context.Context, key activityKey) (activityOutput, *backend.DataResponse) {
	query, failure := activityOperationQuery(ctx, ds.policy, key.cutoff)
	if failure != nil {
		return activityOutput{}, failure
	}
	records, gaps, failure := ds.loki.readActivity(ctx, key.cutoff, query)
	if failure != nil {
		return activityOutput{}, failure
	}
	raw, failure := runPolicyWithin(ctx, ds.policy, map[string]any{
		"to": key.cutoff.UnixMilli(), "view": "activity", "range": key.period, "operation": key.operation,
		"records": records, "partial": len(gaps) != 0,
	}, activityPolicyTimeout)
	if failure != nil {
		return activityOutput{}, failure
	}
	var report activityOutput
	if json.Unmarshal(raw, &report) != nil || report.From == 0 {
		return activityOutput{}, policyFailure(backend.StatusInternal, "Policy executable returned an invalid Activity result")
	}
	report.notices = activityNotices(gaps, report)
	return report, nil
}

func activityOperationQuery(ctx context.Context, policy string, observed time.Time) (string, *backend.DataResponse) {
	query, failure := runPolicy(ctx, policy, map[string]any{
		"to": observed.UnixMilli(), "view": "operationQuery", "range": "7d",
	})
	if failure != nil {
		return "", failure
	}
	var operationQuery string
	if json.Unmarshal(query, &operationQuery) != nil || operationQuery == "" {
		return "", policyFailure(backend.StatusInternal, "Policy executable returned an invalid Activity query")
	}
	return operationQuery, nil
}
