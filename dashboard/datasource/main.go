package main

import (
	"context"
	"encoding/json"
	"errors"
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
)

const (
	pluginID           = "plow-thread-trace-datasource"
	maxQueries         = 8
	maxRange           = 7 * 24 * time.Hour
	queryTimeout       = 12 * time.Second
	ioTimeout          = 4 * time.Second
	tracePolicyTimeout = 8 * time.Second
)

var (
	threadKey = regexp.MustCompile(`^[A-Za-z0-9](?:[A-Za-z0-9:_-]|%[0-9A-Fa-f]{2})*$`)
	tenantID  = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$`)
	minTime   = time.Unix(0, 0)
	maxTime   = time.Unix(0, 1<<63-2)
)

type datasource struct {
	loki            lokiClient
	tempo           *url.URL
	tempoIngest     *url.URL
	threadTraceGate chan struct{}
	policy          string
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
	policy := os.Getenv("PLOW_THREAD_TRACE_COMMAND")
	if !filepath.IsAbs(policy) {
		return nil, errors.New("Set PLOW_THREAD_TRACE_COMMAND to an absolute executable path")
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
		View     string `json:"view"`
		ThreadID string `json:"threadId"`
	}
	if len(query.JSON) > 8<<10 || json.Unmarshal(query.JSON, &model) != nil || model.View != "threadTrace" {
		return backend.ErrDataResponse(backend.StatusBadRequest, "Invalid thread trace query")
	}
	window := query.TimeRange
	if window.From.Before(minTime) || window.To.After(maxTime) || !window.To.After(window.From) || window.To.Sub(window.From) > maxRange {
		return backend.ErrDataResponse(backend.StatusBadRequest, "Select a valid time range of at most 7 days")
	}
	return ds.threadDetail(ctx, window, model.ThreadID)
}

func (ds *datasource) CheckHealth(ctx context.Context, _ *backend.CheckHealthRequest) (*backend.CheckHealthResult, error) {
	info, err := os.Stat(ds.policy)
	if err != nil || !info.Mode().IsRegular() || info.Mode().Perm()&0111 == 0 {
		return &backend.CheckHealthResult{Status: backend.HealthStatusError, Message: "Configured policy executable is unavailable"}, nil
	}
	now := time.Now()
	_, failure := ds.loki.readPage(ctx, backend.TimeRange{From: now.Add(-time.Minute), To: now}, `{plow_source="t3_history"}`, "t3_history", 1)
	if failure != nil {
		return &backend.CheckHealthResult{Status: backend.HealthStatusError, Message: failure.Error.Error()}, nil
	}
	return &backend.CheckHealthResult{Status: backend.HealthStatusOk, Message: "Loki is reachable and the policy executable exists"}, nil
}

func main() {
	if err := grafanads.Manage(pluginID, newDatasource, grafanads.ManageOpts{}); err != nil {
		log.Fatal(err)
	}
}
