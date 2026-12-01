package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"net/url"
	"regexp"
	"time"

	"github.com/grafana/grafana-plugin-sdk-go/backend"
	grafanads "github.com/grafana/grafana-plugin-sdk-go/backend/datasource"
	"github.com/grafana/grafana-plugin-sdk-go/backend/instancemgmt"
)

const (
	pluginID     = "plow-thread-trace-datasource"
	maxQueries   = 8
	maxRange     = 7 * 24 * time.Hour
	queryTimeout = 12 * time.Second
	ioTimeout    = 4 * time.Second
)

var (
	threadKey = regexp.MustCompile(`^[A-Za-z0-9](?:[A-Za-z0-9:_-]|%[0-9A-Fa-f]{2})*$`)
	minTime   = time.Unix(0, 0)
	maxTime   = time.Unix(0, 1<<63-2)
)

type datasource struct {
	db              *sql.DB
	http            *http.Client
	tempo           *url.URL
	tempoIngest     *url.URL
	threadTraceGate chan struct{}
}

func newDatasource(_ context.Context, settings backend.DataSourceInstanceSettings) (instancemgmt.Instance, error) {
	var config struct {
		PostgresHost     string `json:"postgresHost"`
		PostgresDatabase string `json:"postgresDatabase"`
		PostgresUser     string `json:"postgresUser"`
		PostgresSSLMode  string `json:"postgresSslMode"`
		TempoURL         string `json:"tempoUrl"`
		TempoIngestURL   string `json:"tempoIngestUrl"`
	}
	if err := json.Unmarshal(settings.JSONData, &config); err != nil {
		return nil, errors.New("Invalid Plow datasource settings")
	}

	var err error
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
	db, err := openPostgres(config.PostgresHost, config.PostgresDatabase, config.PostgresUser,
		config.PostgresSSLMode, settings.DecryptedSecureJSONData["postgresPassword"])
	if err != nil {
		return nil, err
	}
	return &datasource{
		db: db,
		http: &http.Client{
			Timeout:       ioTimeout,
			CheckRedirect: func(_ *http.Request, _ []*http.Request) error { return http.ErrUseLastResponse },
		},
		tempo:           tempo,
		tempoIngest:     tempoIngest,
		threadTraceGate: make(chan struct{}, 1),
	}, nil
}

func (ds *datasource) Dispose() {
	_ = ds.db.Close()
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
		RunKey   string `json:"runKey"`
	}
	if len(query.JSON) > 8<<10 || json.Unmarshal(query.JSON, &model) != nil || model.View != "threadTrace" {
		return backend.ErrDataResponse(backend.StatusBadRequest, "Invalid thread trace query")
	}
	window := query.TimeRange
	if window.From.Before(minTime) || window.To.After(maxTime) || !window.To.After(window.From) || window.To.Sub(window.From) > maxRange {
		return backend.ErrDataResponse(backend.StatusBadRequest, "Select a valid time range of at most 7 days")
	}
	return ds.threadDetail(ctx, window, model.ThreadID, model.RunKey)
}

func (ds *datasource) CheckHealth(ctx context.Context, _ *backend.CheckHealthRequest) (*backend.CheckHealthResult, error) {
	var ready bool
	err := ds.db.QueryRowContext(ctx, "SELECT EXISTS (SELECT 1 FROM plow_read.thread_trace_publication)").Scan(&ready)
	if err != nil || !ready {
		return &backend.CheckHealthResult{Status: backend.HealthStatusError, Message: "Thread trace publication unavailable"}, nil
	}
	return &backend.CheckHealthResult{Status: backend.HealthStatusOk, Message: "PostgreSQL thread trace publication is readable"}, nil
}

func main() {
	if err := grafanads.Manage(pluginID, newDatasource, grafanads.ManageOpts{}); err != nil {
		log.Fatal(err)
	}
}
