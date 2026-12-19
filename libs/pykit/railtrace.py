# RailShack · 50 Microservices Project by DevOps Shack
# Copyright (c) 2026 DevOps Shack (Aditya Jaiswal) · https://devopsshack.com · https://www.youtube.com/@devopsshack
# SPDX-License-Identifier: Apache-2.0 · Keep this notice and the NOTICE file in any copy or derivative work.
"""Distributed tracing with the standard library only.

Spans travel between services in the W3C "traceparent" header and are sent to Tempo as
OpenTelemetry (OTLP/HTTP JSON). Off unless OTEL_EXPORTER_OTLP_ENDPOINT is set. Exporting never
blocks or fails a request: when the queue is full, spans are dropped. Query strings are never
recorded (they can hold tokens).
"""
import json
import os
import queue
import random
import re
import threading
import time
import urllib.request

SERVER, CLIENT = 2, 3
_PARENT = re.compile(r"^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$")
_INFO = re.compile(r"^/api/[a-z-]+/info$")


def _attrs(d):
    return [{"key": k, "value": {"intValue": str(v)} if isinstance(v, int) else {"stringValue": str(v)}} for k, v in d.items()]


def level(code):
    return "error" if code >= 500 else "warn" if code >= 400 else "info"


class Span:
    def __init__(self, trace_id, parent, name, kind, sampled, attrs):
        self.trace_id, self.parent, self.name, self.kind = trace_id, parent, name, kind
        self.sampled, self.attrs = sampled, attrs
        self.span_id, self.start = os.urandom(8).hex(), time.time_ns()


def ids(span):
    return {"traceId": span.trace_id if span else "", "spanId": span.span_id if span else ""}


def header(span):
    return {"traceparent": f"00-{span.trace_id}-{span.span_id}-{'01' if span.sampled else '00'}"} if span else {}


class Tracer:
    def __init__(self, name, version, pod):
        base = os.environ.get("OTEL_EXPORTER_OTLP_ENDPOINT", "")
        self.url = base.rstrip("/") + "/v1/traces" if base else None
        try:
            self.ratio = float(os.environ.get("OTEL_TRACES_SAMPLER_ARG", "1"))
        except ValueError:
            self.ratio = 1.0
        self.queue = queue.Queue(maxsize=2000)
        self.send_lock = threading.Lock()
        self.resource = _attrs({"service.name": name, "service.version": version, "k8s.pod.name": pod,
                                "telemetry.sdk.language": "python"})
        if self.url:
            threading.Thread(target=self._loop, daemon=True).start()

    def server(self, headers, method, path, name):
        """Continues the caller's trace, or starts a new one."""
        # The UI's health sweep (50 calls every few seconds) stays out of the traces.
        if not self.url or path == "/api/platform/status" or _INFO.match(path):
            return None
        m = _PARENT.match(headers.get("traceparent") or "")
        attrs = {"http.request.method": method, "url.path": path}
        if m:
            return Span(m.group(1), m.group(2), name, SERVER, bool(int(m.group(3), 16) & 1), attrs)
        return Span(os.urandom(16).hex(), "", name, SERVER, random.random() < self.ratio, attrs)

    def client(self, parent, svc, method, path):
        if not parent:
            return None
        return Span(parent.trace_id, parent.span_id, f"{method} {svc}", CLIENT, parent.sampled,
                    {"http.request.method": method, "url.path": path.split("?")[0], "peer.service": svc})

    def end(self, span, code, message=""):
        if not span or not span.sampled:
            return
        if code:
            span.attrs["http.response.status_code"] = code
        failed = message or code >= 500 or (span.kind == CLIENT and code >= 400)
        o = {"traceId": span.trace_id, "spanId": span.span_id, "name": span.name, "kind": span.kind,
             "startTimeUnixNano": str(span.start), "endTimeUnixNano": str(time.time_ns()), "attributes": _attrs(span.attrs),
             "status": {"code": 2, "message": message or f"HTTP {code}"} if failed else {}}
        if span.parent:
            o["parentSpanId"] = span.parent
        try:
            self.queue.put_nowait(o)
        except queue.Full:
            pass

    def flush(self):
        with self.send_lock:
            while True:
                spans = []
                try:
                    while len(spans) < 200:
                        spans.append(self.queue.get_nowait())
                except queue.Empty:
                    pass
                if not spans:
                    return
                data = json.dumps({"resourceSpans": [{"resource": {"attributes": self.resource},
                                   "scopeSpans": [{"scope": {"name": "railshack-kit"}, "spans": spans}]}]}).encode()
                req = urllib.request.Request(self.url, data=data, headers={"Content-Type": "application/json"})
                try:
                    urllib.request.urlopen(req, timeout=3).close()
                except Exception:  # noqa: BLE001  (tracing is best effort)
                    return

    def _loop(self):
        while True:
            time.sleep(2)
            self.flush()
