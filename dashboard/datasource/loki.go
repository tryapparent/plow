package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/url"
	"slices"
	"strconv"
	"time"

	"github.com/grafana/grafana-plugin-sdk-go/backend"
)

const (
	maxResponseBytes = 4 << 20
	maxLineBytes     = 16 << 10
	traceLookback    = 24 * time.Hour
	lokiPageLimit    = 2000
	lokiSplitDepth   = 6
	traceReadTimeout = 7 * time.Second
)

type lokiClient struct {
	endpoint *url.URL
	tenant   string
	token    string
	http     *http.Client
}

type lokiPage struct {
	lines             []string
	clocks            []int64
	warned, oversized bool
}

func (l lokiClient) readPage(ctx context.Context, window backend.TimeRange, query, source string, limit int) (lokiPage, *backend.DataResponse) {
	endpoint := *l.endpoint
	params := endpoint.Query()
	params.Set("query", query)
	params.Set("start", strconv.FormatInt(window.From.UnixNano(), 10))
	params.Set("end", strconv.FormatInt(window.To.UnixNano()+1, 10))
	params.Set("direction", "forward")
	params.Set("limit", strconv.Itoa(limit))
	endpoint.RawQuery = params.Encode()
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint.String(), nil)
	if err != nil {
		return lokiPage{}, lokiFailure(backend.StatusInternal, "Could not build the Loki request")
	}
	request.Header.Set("Accept", "application/json")
	request.Header.Set("X-Loki-Response-Encoding-Flags", "categorize-labels")
	request.Header.Set("X-Scope-OrgID", l.tenant)
	if l.token != "" {
		request.Header.Set("Authorization", "Bearer "+l.token)
	}
	response, err := l.http.Do(request)
	if err != nil {
		return lokiPage{}, lokiTransportFailure(err)
	}
	defer response.Body.Close()
	switch response.StatusCode {
	case http.StatusOK:
	case http.StatusUnauthorized, http.StatusForbidden:
		return lokiPage{}, lokiFailure(backend.StatusForbidden, "Loki denied access. Check the configured tenant and credentials")
	case http.StatusTooManyRequests:
		return lokiPage{}, lokiFailure(backend.StatusTooManyRequests, "Loki rate limited the request")
	case http.StatusRequestTimeout, http.StatusGatewayTimeout:
		return lokiPage{}, lokiFailure(backend.StatusTimeout, "Loki query timed out")
	default:
		return lokiPage{}, lokiFailure(backend.StatusBadGateway, "Loki returned HTTP "+strconv.Itoa(response.StatusCode))
	}

	body, err := io.ReadAll(io.LimitReader(response.Body, maxResponseBytes+1))
	if err != nil {
		return lokiPage{}, lokiTransportFailure(err)
	}
	if len(body) > maxResponseBytes {
		return lokiPage{oversized: true}, nil
	}
	var payload struct {
		Status   string   `json:"status"`
		Warnings []string `json:"warnings"`
		Data     struct {
			ResultType string `json:"resultType"`
			Result     []struct {
				Stream map[string]string   `json:"stream"`
				Values [][]json.RawMessage `json:"values"`
			} `json:"result"`
		} `json:"data"`
	}
	if json.Unmarshal(body, &payload) != nil || payload.Status != "success" || payload.Data.ResultType != "streams" || payload.Data.Result == nil {
		return lokiPage{}, lokiFailure(backend.StatusBadGateway, "Loki returned an invalid stream response")
	}

	var lines []string
	var clocks []int64
	for _, stream := range payload.Data.Result {
		if stream.Stream["plow_source"] != source || stream.Values == nil {
			return lokiPage{}, lokiFailure(backend.StatusBadGateway, "Loki returned an unexpected stream")
		}
		for _, value := range stream.Values {
			if len(lines) == limit {
				return lokiPage{}, lokiFailure(backend.StatusBadGateway, "Loki returned more entries than requested")
			}
			var timestamp, line string
			if len(value) < 2 || len(value) > 3 || json.Unmarshal(value[0], &timestamp) != nil ||
				json.Unmarshal(value[1], &line) != nil || len(line) > maxLineBytes {
				return lokiPage{}, lokiFailure(backend.StatusBadGateway, "Loki returned an invalid log entry")
			}
			ns, err := strconv.ParseInt(timestamp, 10, 64)
			if err != nil || ns < window.From.UnixNano() || ns > window.To.UnixNano() {
				return lokiPage{}, lokiFailure(backend.StatusBadGateway, "Loki returned a log entry with an invalid query timestamp")
			}
			lines = append(lines, line)
			clocks = append(clocks, ns)
		}
	}
	return lokiPage{lines: lines, clocks: clocks, warned: len(payload.Warnings) != 0}, nil
}

func lokiFailure(status backend.Status, message string) *backend.DataResponse {
	response := backend.ErrDataResponseWithSource(status, backend.ErrorSourceDownstream, message)
	return &response
}

func lokiTransportFailure(err error) *backend.DataResponse {
	var networkError net.Error
	switch {
	case errors.Is(err, context.Canceled):
		return lokiFailure(backend.StatusTimeout, "Loki query was canceled")
	case errors.Is(err, context.DeadlineExceeded), errors.As(err, &networkError) && networkError.Timeout():
		return lokiFailure(backend.StatusTimeout, "Loki query timed out")
	default:
		return lokiFailure(backend.StatusBadGateway, "Loki request failed. Check the configured endpoint")
	}
}

type lokiRows struct {
	lines   []string
	bytes   int
	gaps    lokiGap
	failure *backend.DataResponse
}

type lokiGap uint8

const (
	lokiWarning lokiGap = 1 << iota
	lokiPageLines
	lokiPageBytes
	lokiSliceBytes
	lokiReadDeadline
)

func (l lokiClient) readShard(ctx context.Context, read lokiRead, depth, remaining int, pages *int) lokiRows {
	if *pages == 0 {
		return lokiRows{gaps: lokiPageLines}
	}
	if ctx.Err() != nil {
		return lokiRows{gaps: lokiReadDeadline}
	}
	(*pages)--
	limit := lokiPageLimit
	page, failure := l.readPage(ctx, read.window, read.selector(), read.source, limit)
	if failure != nil {
		if failure.Status == backend.StatusTimeout && ctx.Err() != nil {
			return lokiRows{gaps: lokiReadDeadline}
		}
		return lokiRows{failure: failure}
	}
	var gaps lokiGap
	if page.warned {
		gaps |= lokiWarning
	}
	saturated := page.oversized || len(page.lines) == limit
	if saturated && !page.oversized {
		last := slices.Max(page.clocks)
		if last > read.window.From.UnixNano() && *pages > 0 {
			var prefix []string
			for i, ns := range page.clocks {
				if ns < last {
					prefix = append(prefix, page.lines[i])
				}
			}
			older := boundedSlice(prefix, remaining, gaps)
			if older.gaps&lokiSliceBytes != 0 {
				return older
			}
			read.window.From = time.Unix(0, last)
			newer := l.readShard(ctx, read, depth, remaining-older.bytes, pages)
			return mergeSlices(older, newer)
		}
	}
	if saturated && depth > 0 && read.window.To.After(read.window.From) {
		middle := read.window.From.Add(read.window.To.Sub(read.window.From) / 2)
		left, right := read, read
		left.window.To, right.window.From = middle, middle.Add(time.Nanosecond)
		older := l.readShard(ctx, left, depth-1, remaining, pages)
		if older.failure != nil {
			return older
		}
		older.gaps |= gaps
		newer := l.readShard(ctx, right, depth-1, remaining-older.bytes, pages)
		return mergeSlices(older, newer)
	}

	switch {
	case page.oversized:
		gaps |= lokiPageBytes
	case saturated:
		gaps |= lokiPageLines
	}
	return boundedSlice(page.lines, remaining, gaps)
}

func mergeSlices(older, newer lokiRows) lokiRows {
	if newer.failure != nil {
		return newer
	}
	return lokiRows{lines: append(older.lines, newer.lines...), bytes: older.bytes + newer.bytes,
		gaps: older.gaps | newer.gaps}
}

func boundedSlice(lines []string, remaining int, gaps lokiGap) lokiRows {
	slices.Sort(lines)
	bytes := 0
	for i, line := range lines {
		bytes += len(line)
		if bytes > remaining {
			return lokiRows{lines: lines[:i], bytes: bytes - len(line), gaps: gaps | lokiSliceBytes}
		}
	}
	return lokiRows{lines: lines, bytes: bytes, gaps: gaps}
}

type lokiRead struct {
	window backend.TimeRange
	source string
	kinds  string
	query  string
}

func (r lokiRead) selector() string {
	expr := `{plow_source="` + r.source + `"}`
	if r.kinds != "" {
		expr += " |~ `\"(" + r.kinds + ")\"`" +
			` | json plow_kind="kind" | plow_kind=~"` + r.kinds + `"`
	}
	return expr + r.query + ` | drop plow_kind, event_id, observed_timestamp, detected_level, run_id, session_id, call_id`
}
