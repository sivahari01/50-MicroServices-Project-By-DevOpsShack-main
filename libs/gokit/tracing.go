// RailShack · 50 Microservices Project by DevOps Shack
// Copyright (c) 2026 DevOps Shack (Aditya Jaiswal) · https://devopsshack.com · https://www.youtube.com/@devopsshack
// SPDX-License-Identifier: Apache-2.0 · Keep this notice and the NOTICE file in any copy or derivative work.

package kit

// Distributed tracing with the standard library only. Spans travel between services in the
// W3C "traceparent" header and are sent to Tempo as OpenTelemetry (OTLP/HTTP JSON).
// Off unless OTEL_EXPORTER_OTLP_ENDPOINT is set. Exporting never blocks or fails a request:
// when the queue is full, spans are dropped. Query strings are never recorded (they can hold tokens).

import (
	"bytes"
	crand "crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"math/rand"
	"net/http"
	"os"
	"regexp"
	"strconv"
	"strings"
	"time"
)

const (
	spanServer = 2
	spanClient = 3
)

type span struct {
	traceID, id, parent, name string
	kind                      int
	start                     time.Time
	sampled                   bool
	attrs                     map[string]any
}

type tracer struct {
	url      string
	ratio    float64
	resource []map[string]any
	queue    chan map[string]any
	stop     chan struct{}
	done     chan struct{}
	client   *http.Client
}

var (
	traceparentRx = regexp.MustCompile(`^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$`)
	infoPathRx    = regexp.MustCompile(`^/api/[a-z-]+/info$`)
)

func newTracer(service, version string) *tracer {
	base := os.Getenv("OTEL_EXPORTER_OTLP_ENDPOINT")
	if base == "" {
		return nil
	}
	ratio := 1.0
	if f, err := strconv.ParseFloat(os.Getenv("OTEL_TRACES_SAMPLER_ARG"), 64); err == nil {
		ratio = f
	}
	t := &tracer{url: strings.TrimRight(base, "/") + "/v1/traces", ratio: ratio,
		queue: make(chan map[string]any, 2000), stop: make(chan struct{}), done: make(chan struct{}),
		client: &http.Client{Timeout: 3 * time.Second},
		resource: otlpAttrs(map[string]any{"service.name": service, "service.version": version,
			"k8s.pod.name": Pod(), "telemetry.sdk.language": "go"})}
	go t.loop()
	return t
}

func randomHex(n int) string {
	b := make([]byte, n)
	crand.Read(b)
	return hex.EncodeToString(b)
}

// skipTrace leaves the UI's health sweep (50 calls every few seconds) out of the traces.
func skipTrace(path string) bool {
	return path == "/api/platform/status" || infoPathRx.MatchString(path)
}

// startServer continues the caller's trace, or starts a new one.
func (s *Service) startServer(r *http.Request, name string) *span {
	if s.tracer == nil || skipTrace(r.URL.Path) {
		return nil
	}
	sp := &span{id: randomHex(8), name: name, kind: spanServer, start: time.Now(),
		attrs: map[string]any{"http.request.method": r.Method, "url.path": r.URL.Path}}
	if m := traceparentRx.FindStringSubmatch(r.Header.Get("traceparent")); m != nil {
		flags, _ := strconv.ParseUint(m[3], 16, 8)
		sp.traceID, sp.parent, sp.sampled = m[1], m[2], flags&1 == 1
	} else {
		sp.traceID, sp.sampled = randomHex(16), rand.Float64() < s.tracer.ratio
	}
	return sp
}

func (s *Service) endSpan(sp *span, code int, errMsg string) {
	if sp == nil || !sp.sampled {
		return
	}
	if code > 0 {
		sp.attrs["http.response.status_code"] = code
	}
	status := map[string]any{}
	if errMsg != "" || code >= 500 || (sp.kind == spanClient && code >= 400) {
		if errMsg == "" {
			errMsg = fmt.Sprintf("HTTP %d", code)
		}
		status = map[string]any{"code": 2, "message": errMsg}
	}
	o := map[string]any{"traceId": sp.traceID, "spanId": sp.id, "name": sp.name, "kind": sp.kind,
		"startTimeUnixNano": strconv.FormatInt(sp.start.UnixNano(), 10),
		"endTimeUnixNano":   strconv.FormatInt(time.Now().UnixNano(), 10),
		"attributes":        otlpAttrs(sp.attrs), "status": status}
	if sp.parent != "" {
		o["parentSpanId"] = sp.parent
	}
	select {
	case s.tracer.queue <- o:
	default: // queue full: drop the span, never slow the request down
	}
}

// Do sends a request to another service as a client span and passes the trace on.
func (c *Ctx) Do(client *http.Client, svc string, req *http.Request) (*http.Response, error) {
	if c.span == nil {
		return client.Do(req)
	}
	sp := &span{traceID: c.span.traceID, id: randomHex(8), parent: c.span.id, name: req.Method + " " + svc,
		kind: spanClient, start: time.Now(), sampled: c.span.sampled,
		attrs: map[string]any{"http.request.method": req.Method, "url.path": req.URL.Path, "peer.service": svc}}
	flags := "00"
	if sp.sampled {
		flags = "01"
	}
	req.Header.Set("traceparent", "00-"+sp.traceID+"-"+sp.id+"-"+flags)
	resp, err := client.Do(req)
	if err != nil {
		c.S.endSpan(sp, 0, svc+" unreachable or timed out")
		return resp, err
	}
	c.S.endSpan(sp, resp.StatusCode, "")
	return resp, nil
}

func (c *Ctx) traceIDs() (string, string) {
	if c.span == nil {
		return "", ""
	}
	return c.span.traceID, c.span.id
}

func logLevel(code int) string {
	switch {
	case code >= 500:
		return "error"
	case code >= 400:
		return "warn"
	}
	return "info"
}

func (t *tracer) loop() {
	defer close(t.done)
	tick := time.NewTicker(2 * time.Second)
	defer tick.Stop()
	var batch []map[string]any
	flush := func() {
		if len(batch) > 0 {
			t.send(batch)
			batch = nil
		}
	}
	for {
		select {
		case o := <-t.queue:
			if batch = append(batch, o); len(batch) >= 200 {
				flush()
			}
		case <-tick.C:
			flush()
		case <-t.stop:
			for {
				select {
				case o := <-t.queue:
					batch = append(batch, o)
				default:
					flush()
					return
				}
			}
		}
	}
}

func (t *tracer) send(spans []map[string]any) {
	b, _ := json.Marshal(map[string]any{"resourceSpans": []any{map[string]any{
		"resource":   map[string]any{"attributes": t.resource},
		"scopeSpans": []any{map[string]any{"scope": map[string]any{"name": "railshack-kit"}, "spans": spans}}}}})
	resp, err := t.client.Post(t.url, "application/json", bytes.NewReader(b))
	if err != nil {
		return // tracing is best effort
	}
	io.Copy(io.Discard, resp.Body)
	resp.Body.Close()
}

// close sends what is still queued (called on shutdown).
func (t *tracer) close() {
	if t != nil {
		close(t.stop)
		<-t.done
	}
}

func otlpAttrs(m map[string]any) []map[string]any {
	out := make([]map[string]any, 0, len(m))
	for k, v := range m {
		val := map[string]any{"stringValue": fmt.Sprint(v)}
		if n, ok := v.(int); ok {
			val = map[string]any{"intValue": strconv.Itoa(n)}
		}
		out = append(out, map[string]any{"key": k, "value": val})
	}
	return out
}
