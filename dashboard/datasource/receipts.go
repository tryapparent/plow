package main

import (
	"encoding/json"
	"fmt"
	"regexp"
	"strconv"
	"strings"
)

var codexReceiptID = regexp.MustCompile(`^[A-Za-z0-9._:-]{1,256}$`)
var codexCaptureScope = regexp.MustCompile(`^[A-Za-z0-9_-]{1,48}$`)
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

func codexTurnReceiptQuery(thread string, span threadSpan) string {
	key, native := strings.CutPrefix(thread, "codex:")
	scope, session, scoped := strings.Cut(key, ":")
	turn, run := strings.CutPrefix(span.ID, "run:")
	if !native || !scoped || !run || !codexCaptureScope.MatchString(scope) ||
		!codexReceiptID.MatchString(session) || !codexReceiptID.MatchString(turn) ||
		!codexReceiptID.MatchString(span.EvidenceID) || span.Start <= 0 || span.End < span.Start {
		return ""
	}

	expr := fmt.Sprintf(`{plow_source="codex_history"}
| json kind="kind", scope="scope", session="sessionId", turn="turnId", phase="phase", event="eventId", clock="timestampMs"
| kind="codex_turn" and scope=%q and session=%q and turn=%q
| ((phase="started" and clock="%d" and event=%q) or (phase=%q and clock="%d"))
| line_format %q
| keep plow_source, phase`, scope, session, turn, span.Start, span.EvidenceID, span.Status, span.End,
		`{{ .phase }} · {{ .event }} · {{ .clock }} ms UTC`)
	return sourceReceiptQuery(span.Start, span.End+1, 4, expr)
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
