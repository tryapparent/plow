package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/grafana/grafana-plugin-sdk-go/backend"
	"github.com/grafana/grafana-plugin-sdk-go/data"
	collector "go.opentelemetry.io/proto/otlp/collector/trace/v1"
	common "go.opentelemetry.io/proto/otlp/common/v1"
	resource "go.opentelemetry.io/proto/otlp/resource/v1"
	trace "go.opentelemetry.io/proto/otlp/trace/v1"
	"google.golang.org/protobuf/proto"
)

type threadSpan struct {
	ID, Parent, Name, Source, EvidenceID, Status, URL string
	Start, End                                        int64
}

type threadTrace struct {
	Spans              []threadSpan
	Unknown            int
	Partial, CIPartial bool
}

func (ds *datasource) threadDetail(ctx context.Context, window backend.TimeRange, thread string) backend.DataResponse {
	if !historyID.MatchString(thread) || len(thread) > 512 {
		return backend.ErrDataResponse(backend.StatusBadRequest, "Enter a valid thread key or open a thread from Activity")
	}
	if ds.tempoIngest == nil || ds.tempo == nil {
		return backend.ErrDataResponse(backend.Status(http.StatusServiceUnavailable), "Thread traces need Tempo query and ingest endpoints")
	}

	select {
	case ds.threadTraceGate <- struct{}{}:
		defer func() { <-ds.threadTraceGate }()
	case <-ctx.Done():
		return *lokiTransportFailure(ctx.Err())
	}

	report, failure := ds.loadThreadTrace(ctx, window, thread)
	if failure != nil {
		return *failure
	}
	if len(report.Spans) == 0 {
		message := "No measured spans for this thread. Check the thread key and widen the time range."
		if report.Partial || report.CIPartial || report.Unknown != 0 {
			message = "No measured spans for this thread in the available evidence. Check collection or adjust the time range."
		}
		return backend.ErrDataResponse(backend.StatusNotFound, message)
	}
	if len(report.Spans) > 1000 {
		return backend.ErrDataResponse(backend.StatusBadRequest, "This thread has more than 1,000 spans. Narrow the time range.")
	}

	id, failure := ds.publishThreadTrace(ctx, thread, report)
	if failure != nil {
		return *failure
	}
	coverage := "Select a span to inspect its timing and source."
	if report.Partial || report.CIPartial {
		coverage = "Partial evidence. Check collection or narrow the time range."
	}
	if report.Unknown != 0 {
		coverage += " Records with unknown timing: " + strconv.Itoa(report.Unknown) + "."
	}
	return backend.DataResponse{Frames: data.Frames{data.NewFrame("Thread trace",
		data.NewField("Trace ID", nil, []string{id}),
		data.NewField("Coverage", nil, []string{coverage}))}}
}

func (ds *datasource) loadThreadTrace(ctx context.Context, window backend.TimeRange, thread string) (threadTrace, *backend.DataResponse) {
	readCtx, cancel := context.WithTimeout(ctx, activityReadTimeout)
	defer cancel()
	readWindow := backend.TimeRange{From: window.From.Add(-activityDay), To: window.To}
	if readWindow.From.Before(minTime) {
		readWindow.From = minTime
	}
	owner := strconv.Quote(thread)
	reads := []activityRead{
		{window: readWindow, source: "t3_history", kinds: "t3_activity_run|operation",
			query: ` | json trace_thread="threadKey", trace_owner="threadId" | trace_thread=` + owner +
				` or trace_owner=` + owner + ` | drop trace_thread, trace_owner`},
		{window: readWindow, source: "t3_history", kinds: "t3_ci_link|t3_pr_link"},
		{window: readWindow, source: "github_history", kinds: "github_actions_attempt|github_actions_job|github_actions_step"},
	}
	results := make([]activityRows, len(reads))
	var readers sync.WaitGroup
	for i, read := range reads {
		readers.Go(func() {
			pages := 31
			results[i] = ds.loki.readActivityShard(readCtx, read, activitySplitDepth, maxResponseBytes, &pages)
		})
	}
	readers.Wait()

	records := make(map[string][]string)
	for i, result := range results {
		if result.failure != nil {
			return threadTrace{}, result.failure
		}
		source := reads[i].source
		records[source] = append(records[source], result.lines...)
	}
	ciPartial := results[1].gaps != 0 || results[2].gaps != 0
	raw, failure := runPolicyWithin(ctx, ds.policy, map[string]any{
		"view": "threadTrace", "threadId": thread, "from": window.From.UnixMilli(), "to": window.To.UnixMilli(),
		"observedMs": time.Now().UnixMilli(), "records": records, "partial": results[0].gaps != 0 || ciPartial, "ciPartial": ciPartial,
	}, activityPolicyTimeout)
	if failure != nil {
		return threadTrace{}, failure
	}
	var report threadTrace
	if json.Unmarshal(raw, &report) != nil || report.Spans == nil {
		return threadTrace{}, policyFailure(backend.StatusInternal, "Invalid thread trace analysis")
	}
	return report, nil
}

func traceAttribute(key, value string) *common.KeyValue {
	return &common.KeyValue{Key: key, Value: &common.AnyValue{Value: &common.AnyValue_StringValue{StringValue: value}}}
}

func spanID(key string) []byte {
	hash := sha256.Sum256([]byte(key))
	return hash[:8]
}

func threadTracePayload(thread string, report threadTrace) (string, []byte, error) {
	slices.SortFunc(report.Spans, func(a, b threadSpan) int { return strings.Compare(a.ID, b.ID) })
	minStart, maxEnd := report.Spans[0].Start, report.Spans[0].End
	parentIDs := make(map[string][]byte, len(report.Spans))
	for _, row := range report.Spans {
		parentIDs[row.ID] = spanID(row.ID)
		minStart, maxEnd = min(minStart, row.Start), max(maxEnd, row.End)
	}
	rootID := spanID("plow.thread")
	root := &trace.Span{
		SpanId: rootID, Name: "Thread activity",
		StartTimeUnixNano: uint64(minStart) * 1_000_000, EndTimeUnixNano: uint64(maxEnd) * 1_000_000,
		Attributes: []*common.KeyValue{
			traceAttribute("plow.thread.key", thread),
			traceAttribute("plow.trace.kind", "Reconstructed from retained evidence"),
			traceAttribute("plow.evidence.partial", strconv.FormatBool(report.Partial)),
			traceAttribute("plow.ci.partial", strconv.FormatBool(report.CIPartial)),
			traceAttribute("plow.evidence.unknown_timing", strconv.Itoa(report.Unknown)),
		},
	}
	t3Spans, ciSpans := []*trace.Span{root}, []*trace.Span{}
	for _, row := range report.Spans {
		parent := parentIDs[row.Parent]
		if parent == nil {
			parent = rootID
		}
		span := &trace.Span{
			SpanId: parentIDs[row.ID], ParentSpanId: parent, Name: row.Name,
			StartTimeUnixNano: uint64(row.Start) * 1_000_000, EndTimeUnixNano: uint64(row.End) * 1_000_000,
			Attributes: []*common.KeyValue{traceAttribute("plow.source", row.Source), traceAttribute("plow.evidence.id", row.EvidenceID)},
		}
		if row.Status != "" {
			span.Attributes = append(span.Attributes, traceAttribute("plow.source.status", row.Status))
		}
		if row.URL != "" {
			span.Attributes = append(span.Attributes, traceAttribute("plow.source.url", row.URL))
		}
		switch row.Status {
		case "failure", "failed", "timed_out":
			span.Status = &trace.Status{Code: trace.Status_STATUS_CODE_ERROR}
		}
		if row.Source == "github_history" {
			ciSpans = append(ciSpans, span)
		} else {
			t3Spans = append(t3Spans, span)
		}
	}
	envelope := &collector.ExportTraceServiceRequest{
		ResourceSpans: []*trace.ResourceSpans{threadTraceResource("T3", t3Spans)},
	}
	if len(ciSpans) != 0 {
		envelope.ResourceSpans = append(envelope.ResourceSpans, threadTraceResource("GitHub Actions", ciSpans))
	}
	content, err := proto.Marshal(envelope)
	if err != nil {
		return "", nil, err
	}
	hash := sha256.Sum256(content)
	for _, group := range envelope.ResourceSpans {
		for _, span := range group.ScopeSpans[0].Spans {
			span.TraceId = hash[:16]
		}
	}
	payload, err := proto.Marshal(envelope)
	return hex.EncodeToString(hash[:16]), payload, err
}

func threadTraceResource(service string, spans []*trace.Span) *trace.ResourceSpans {
	return &trace.ResourceSpans{
		Resource:   &resource.Resource{Attributes: []*common.KeyValue{traceAttribute("service.name", service)}},
		ScopeSpans: []*trace.ScopeSpans{{Scope: &common.InstrumentationScope{Name: "plow.thread"}, Spans: spans}},
	}
}

func (ds *datasource) threadTraceExists(ctx context.Context, id string) (bool, *backend.DataResponse) {
	lookup := ds.tempo.JoinPath("..", "v2", "traces", id)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, lookup.String(), nil)
	if err != nil {
		return false, policyFailure(backend.StatusInternal, "Could not build the Tempo lookup")
	}
	response, err := ds.loki.http.Do(req)
	if err != nil {
		return false, policyFailure(backend.StatusBadGateway, "Tempo lookup failed. Retry after Tempo recovers.")
	}
	response.Body.Close()
	switch response.StatusCode {
	case http.StatusOK:
		return true, nil
	case http.StatusNotFound:
		return false, nil
	default:
		return false, policyFailure(backend.StatusBadGateway, "Tempo lookup failed. Retry after Tempo recovers.")
	}
}

func (ds *datasource) publishThreadTrace(ctx context.Context, thread string, report threadTrace) (string, *backend.DataResponse) {
	id, payload, err := threadTracePayload(thread, report)
	if err != nil {
		return "", policyFailure(backend.StatusInternal, "Could not encode the thread trace")
	}
	if exists, failure := ds.threadTraceExists(ctx, id); exists || failure != nil {
		return id, failure
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, ds.tempoIngest.String(), bytes.NewReader(payload))
	if err != nil {
		return "", policyFailure(backend.StatusInternal, "Could not build the Tempo ingest request")
	}
	req.Header.Set("Content-Type", "application/x-protobuf")
	response, err := ds.loki.http.Do(req)
	if err != nil {
		return "", policyFailure(backend.StatusBadGateway, "Tempo ingest failed. Retry after Tempo recovers.")
	}
	defer response.Body.Close()
	body, err := io.ReadAll(io.LimitReader(response.Body, 64<<10))
	var receipt collector.ExportTraceServiceResponse
	if err != nil || response.StatusCode != http.StatusOK || proto.Unmarshal(body, &receipt) != nil ||
		receipt.GetPartialSuccess().GetRejectedSpans() > 0 {
		return "", policyFailure(backend.StatusBadGateway, "Tempo did not accept the complete thread trace")
	}
	readyCtx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	tick := time.NewTicker(150 * time.Millisecond)
	defer tick.Stop()
	for {
		if exists, failure := ds.threadTraceExists(readyCtx, id); exists || failure != nil {
			return id, failure
		}
		select {
		case <-tick.C:
		case <-readyCtx.Done():
			return "", policyFailure(backend.StatusTimeout, "Tempo accepted the thread trace but it is not yet readable. Refresh to retry.")
		}
	}
}
