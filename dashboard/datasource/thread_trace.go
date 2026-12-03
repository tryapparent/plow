package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"regexp"
	"slices"
	"strconv"
	"strings"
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
	ID, Parent, Name, Source, EvidenceID, Status, URL           string
	ToolName, ToolInput, Classification, ActivityClassification string
	Start, End                                                  int64
}

type threadTrace struct {
	Spans               []threadSpan
	Unknown             int
	Partial, CIPartial  bool
	WindowStart, Cutoff int64
	RunKey              string
	Published           time.Time
	Diagnostics         *string
}

var codexReceiptID = regexp.MustCompile(`^[A-Za-z0-9._:-]{1,256}$`)
var githubReceiptID = regexp.MustCompile(`^[A-Za-z0-9._:/-]{1,256}$`)
var githubReceiptNumber = regexp.MustCompile(`^[1-9][0-9]{0,19}$`)
var githubReceiptJobStep = regexp.MustCompile(`^([a-f0-9]{40})/job/([1-9][0-9]{0,19})/step/([1-9][0-9]{0,9})$`)

func receiptKeyPart(key string) (string, string, bool) {
	size, identity, ok := strings.Cut(key, ":")
	length, err := strconv.Atoi(size)
	if !ok || err != nil || length <= 0 || length >= len(identity) {
		return "", "", false
	}
	return identity[:length], identity[length:], true
}

func codexReceiptQuery(span threadSpan) string {
	key, ok := strings.CutPrefix(span.ID, "codex:")
	if !ok {
		return ""
	}
	session, call, ok := receiptKeyPart(key)
	if !ok || call != span.EvidenceID || !codexReceiptID.MatchString(session) || !codexReceiptID.MatchString(call) {
		return ""
	}
	expr := fmt.Sprintf(`{plow_source="codex_history"}
| json receipt_session="sessionId", receipt_call="callId", receipt_kind="kind", receipt_event="eventId"
| receipt_session=%q and receipt_call=%q
| receipt_kind=~"function_call|function_call_output"
| line_format %q
| keep plow_source, receipt_kind`, session, call,
		`{{ if eq .receipt_kind "function_call" }}Request{{ else }}Result{{ end }} · {{ .receipt_event }}`)
	return sourceReceiptQuery(span.Start, span.End+1, 20, expr)
}

func githubVerifierReceiptQuery(span threadSpan) string {
	if span.Classification != "Grafana integration" && span.Classification != "Platform verification" {
		return ""
	}
	key, ok := strings.CutPrefix(span.ID, "ci:16:tryapparent/plow")
	if !ok || span.ToolName != "bash" || span.ToolInput == "" ||
		!githubReceiptID.MatchString(span.EvidenceID) || span.Start <= 0 || span.End < span.Start {
		return ""
	}
	run, key, runOK := receiptKeyPart(key)
	attempt, key, attemptOK := receiptKeyPart(key)
	jobStep := githubReceiptJobStep.FindStringSubmatch(key)
	if !runOK || !attemptOK || !githubReceiptNumber.MatchString(run) ||
		!githubReceiptNumber.MatchString(attempt) || jobStep == nil {
		return ""
	}
	head, job, step := jobStep[1], jobStep[2], jobStep[3]
	expr := fmt.Sprintf(`{plow_source="github_history"}
| json kind="kind", repo="repository", run="runId", attempt="attempt", head="headSha", job="jobId", step="stepNumber", event="eventId", started="startedMs", completed="completedMs", command="toolInput"
| kind="github_actions_step" and repo="tryapparent/plow" and run=%q and attempt=%q and head=%q and job=%q and step=%q and event=%q
| started="%d" and completed="%d" and command=%q
| label_format indexed="{{ unixEpochNanos __timestamp__ }}"
| indexed="%d000000"
| line_format %q
| keep plow_source`, run, attempt, head, job, step, span.EvidenceID, span.Start, span.End, span.ToolInput, span.End,
		`{{ .repo }} · Run {{ .run }} · Attempt {{ .attempt }} · Job {{ .job }} · Step {{ .step }} · {{ .event }} · {{ .command }} · GitHub start {{ .started }} ms · GitHub completion {{ .completed }} ms`)
	return sourceReceiptQuery(span.End, span.End+1, 1, expr)
}

func sourceReceiptQuery(from, to int64, maxLines int, expr string) string {
	payload, err := json.Marshal(map[string]any{
		"from": strconv.FormatInt(from, 10),
		"to":   strconv.FormatInt(to, 10),
		"queries": []map[string]any{{
			"refId": "A", "expr": expr, "queryType": "range", "maxLines": maxLines,
			"datasource": map[string]string{"type": "loki", "uid": "plow-source-evidence"},
		}},
	})
	if err != nil {
		return ""
	}
	return string(payload)
}

func (ds *datasource) threadDetail(ctx context.Context, window backend.TimeRange, thread, run string) backend.DataResponse {
	if !threadKey.MatchString(thread) || len(thread) > 512 {
		return backend.ErrDataResponse(backend.StatusBadRequest, "Enter a valid thread key or open a thread from Overview")
	}
	if run != "" && (!strings.HasPrefix(run, "run:") || len(run) <= 4 || len(run) > 512 || !threadKey.MatchString(run)) {
		return backend.ErrDataResponse(backend.StatusBadRequest, "Invalid run key")
	}
	if ds.tempoIngest == nil || ds.tempo == nil {
		return backend.ErrDataResponse(backend.Status(http.StatusServiceUnavailable), "Thread traces need Tempo query and ingest endpoints")
	}

	select {
	case ds.threadTraceGate <- struct{}{}:
		defer func() { <-ds.threadTraceGate }()
	case <-ctx.Done():
		return *policyFailure(backend.StatusTimeout, "Thread trace request timed out")
	}

	report, failure := ds.loadThreadTrace(ctx, window, thread, run)
	if failure != nil {
		return *failure
	}
	if report.Cutoff == 0 {
		return backend.ErrDataResponse(backend.Status(http.StatusServiceUnavailable), "The first thread trace publication is pending.")
	}
	if window.From.UnixMilli() > report.Cutoff || window.To.UnixMilli() < report.WindowStart {
		return backend.ErrDataResponse(backend.StatusNotFound, "Select a time range within the latest 48 hours of published thread traces.")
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
	coverage := "Published through " + time.UnixMilli(report.Cutoff).UTC().Format("Jan 02, 15:04 UTC") + "."
	if window.From.UnixMilli() < report.WindowStart {
		coverage += " Coverage starts " + time.UnixMilli(report.WindowStart).UTC().Format("Jan 02, 15:04 UTC") + "."
	}
	if report.CIPartial {
		coverage += " CI links are incomplete."
	} else if report.Partial {
		coverage += " Partial source coverage."
	}
	if report.Unknown != 0 {
		coverage += " Records with unknown timing across this published thread: " + strconv.Itoa(report.Unknown) + "."
	}
	return backend.DataResponse{Frames: data.Frames{data.NewFrame("Thread trace",
		data.NewField("Trace ID", nil, []string{id}),
		data.NewField("Coverage", nil, []string{coverage}),
		data.NewField("Source cutoff", nil, []time.Time{time.UnixMilli(report.Cutoff).UTC()}),
		data.NewField("Coverage diagnostics", nil, []*string{report.Diagnostics}),
		data.NewField("Published", nil, []time.Time{report.Published}))}}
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
			traceAttribute("plow.trace.kind", "Prepared in PostgreSQL"),
			traceAttribute("plow.evidence.partial", strconv.FormatBool(report.Partial)),
			traceAttribute("plow.ci.partial", strconv.FormatBool(report.CIPartial)),
			traceAttribute("plow.evidence.unknown_timing", strconv.Itoa(report.Unknown)),
		},
	}
	if report.RunKey != "" {
		root.Attributes = append(root.Attributes, traceAttribute("plow.run.key", report.RunKey))
	}
	t3Spans, ciSpans, codexSpans, estimatedSpans := []*trace.Span{root}, []*trace.Span{}, []*trace.Span{}, []*trace.Span{}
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
		if strings.HasPrefix(row.Status, "estimated_") && row.Source == "transform" {
			span.Attributes = append(span.Attributes, traceAttribute("plow.timing.method", row.Status))
		} else if row.Status != "" {
			span.Attributes = append(span.Attributes, traceAttribute("plow.source.status", row.Status))
		}
		if row.URL != "" {
			span.Attributes = append(span.Attributes, traceAttribute("plow.source.url", row.URL))
			if _, step, ok := strings.Cut(row.URL, "#step:"); ok {
				number, _, _ := strings.Cut(step, ":")
				span.Attributes = append(span.Attributes, traceAttribute("plow.github.step.number", number))
				if row.Source == "github_history" {
					span.Attributes = append(span.Attributes, traceAttribute("plow.timing.method", "github_step_clock"))
				}
			}
		}
		if row.ToolName != "" {
			span.Attributes = append(span.Attributes, traceAttribute("plow.tool.name", row.ToolName))
		}
		if row.ToolInput != "" {
			span.Attributes = append(span.Attributes, traceAttribute("plow.tool.input", row.ToolInput))
		}
		if row.ActivityClassification != "" {
			span.Attributes = append(span.Attributes, traceAttribute("plow.activity.classification", row.ActivityClassification))
		}
		if row.ActivityClassification == "wait_group" {
			span.Attributes = append(span.Attributes, traceAttribute("plow.timing.basis", "Bounds of linked wait calls. The critical path credits observed blocking intervals and excludes gaps between calls."))
		}
		if row.Source == "t3_history" && row.ActivityClassification == "model_call" {
			span.Attributes = append(span.Attributes, traceAttribute("plow.timing.basis", "Enclosing agent run elapsed time. Model call credits intervals to the run and can include harness overhead."))
		}
		if row.Source == "codex_history" && (row.ActivityClassification == "tool_call" || row.ActivityClassification == "process_wait") {
			basis := "Elapsed time from Codex tool request to result."
			if row.ActivityClassification == "process_wait" {
				basis = "Codex request to result. Process runtime is unknown."
			}
			span.Attributes = append(span.Attributes, traceAttribute("plow.timing.basis", basis))
			if query := codexReceiptQuery(row); query != "" {
				span.Attributes = append(span.Attributes, traceAttribute("plow.evidence.query", query))
			}
		}
		if row.Source == "github_history" {
			if query := githubVerifierReceiptQuery(row); query != "" {
				span.Attributes = append(span.Attributes, traceAttribute("plow.evidence.query", query))
			}
		}
		if row.Classification != "" {
			span.Attributes = append(span.Attributes, traceAttribute("plow.command.classification", row.Classification))
		}
		switch row.Status {
		case "failure", "failed", "timed_out":
			span.Status = &trace.Status{Code: trace.Status_STATUS_CODE_ERROR}
		}
		switch row.Source {
		case "github_history":
			ciSpans = append(ciSpans, span)
		case "codex_history":
			codexSpans = append(codexSpans, span)
		case "transform":
			estimatedSpans = append(estimatedSpans, span)
		default:
			t3Spans = append(t3Spans, span)
		}
	}
	envelope := &collector.ExportTraceServiceRequest{
		ResourceSpans: []*trace.ResourceSpans{threadTraceResource("T3", t3Spans)},
	}
	if len(ciSpans) != 0 {
		envelope.ResourceSpans = append(envelope.ResourceSpans, threadTraceResource("GitHub Actions", ciSpans))
	}
	if len(codexSpans) != 0 {
		envelope.ResourceSpans = append(envelope.ResourceSpans, threadTraceResource("Codex", codexSpans))
	}
	if len(estimatedSpans) != 0 {
		envelope.ResourceSpans = append(envelope.ResourceSpans, threadTraceResource("Transform", estimatedSpans))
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
	lookup := ds.tempo.JoinPath("..", "traces", id)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, lookup.String(), nil)
	if err != nil {
		return false, policyFailure(backend.StatusInternal, "Could not build the Tempo lookup")
	}
	response, err := ds.http.Do(req)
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
	response, err := ds.http.Do(req)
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
