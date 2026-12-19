// RailShack · 50 Microservices Project by DevOps Shack
// Copyright (c) 2026 DevOps Shack (Aditya Jaiswal) · https://devopsshack.com · https://www.youtube.com/@devopsshack
// SPDX-License-Identifier: Apache-2.0 · Keep this notice and the NOTICE file in any copy or derivative work.

// Distributed tracing with Node's built-in modules only. Spans travel between services in the W3C
// "traceparent" header and are sent to Tempo as OpenTelemetry (OTLP/HTTP JSON). Off unless
// OTEL_EXPORTER_OTLP_ENDPOINT is set. Exporting never blocks or fails a request: when the queue is
// full, spans are dropped. Query strings are never recorded (they can hold tokens).
'use strict';
const crypto = require('crypto');

const SERVER = 2, CLIENT = 3, MAX_QUEUE = 2000, MAX_BATCH = 200;
const hex = (n) => crypto.randomBytes(n).toString('hex');
const nowNs = () => BigInt(Math.round((performance.timeOrigin + performance.now()) * 1000)) * 1000n;
const attrs = (o) => Object.entries(o).map(([key, v]) => ({ key,
  value: Number.isInteger(v) ? { intValue: String(v) } : { stringValue: String(v) } }));
// The UI's health sweep (50 calls every few seconds) stays out of the traces.
const skip = (p) => p === '/api/platform/status' || /^\/api\/[a-z-]+\/info$/.test(p);

function tracer(name, version, podName) {
  const base = process.env.OTEL_EXPORTER_OTLP_ENDPOINT;
  const arg = parseFloat(process.env.OTEL_TRACES_SAMPLER_ARG);
  const ratio = Number.isNaN(arg) ? 1 : arg;
  const queue = [];

  async function flush() {
    while (queue.length) {
      const spans = queue.splice(0, MAX_BATCH);
      try {
        const r = await fetch(`${base.replace(/\/+$/, '')}/v1/traces`, { method: 'POST', signal: AbortSignal.timeout(3000),
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ resourceSpans: [{
            resource: { attributes: attrs({ 'service.name': name, 'service.version': version, 'k8s.pod.name': podName, 'telemetry.sdk.language': 'nodejs' }) },
            scopeSpans: [{ scope: { name: 'railshack-kit' }, spans }] }] }) });
        await r.arrayBuffer();
      } catch { return; } // tracing is best effort
    }
  }
  if (base) setInterval(flush, 2000).unref();

  return {
    flush: () => (base ? flush() : Promise.resolve()),
    // Continues the caller's trace, or starts a new one.
    server(req, pathname, spanName) {
      if (!base || skip(pathname)) return null;
      const m = /^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$/.exec(req.headers.traceparent || '');
      return { traceId: m ? m[1] : hex(16), spanId: hex(8), parent: m ? m[2] : '', name: spanName, kind: SERVER, start: nowNs(),
        sampled: m ? (parseInt(m[3], 16) & 1) === 1 : Math.random() < ratio,
        attrs: { 'http.request.method': req.method, 'url.path': pathname } };
    },
    client(parent, svc, method, p) {
      if (!parent) return null;
      return { traceId: parent.traceId, spanId: hex(8), parent: parent.spanId, name: `${method} ${svc}`, kind: CLIENT, start: nowNs(),
        sampled: parent.sampled, attrs: { 'http.request.method': method, 'url.path': p.split('?')[0], 'peer.service': svc } };
    },
    header: (s) => (s ? { traceparent: `00-${s.traceId}-${s.spanId}-${s.sampled ? '01' : '00'}` } : {}),
    end(s, code, message) {
      if (!s || !s.sampled || queue.length >= MAX_QUEUE) return;
      if (code) s.attrs['http.response.status_code'] = code;
      const failed = message || code >= 500 || (s.kind === CLIENT && code >= 400);
      queue.push({ traceId: s.traceId, spanId: s.spanId, ...(s.parent ? { parentSpanId: s.parent } : {}), name: s.name, kind: s.kind,
        startTimeUnixNano: String(s.start), endTimeUnixNano: String(nowNs()), attributes: attrs(s.attrs),
        status: failed ? { code: 2, message: message || `HTTP ${code}` } : {} });
    },
  };
}

const level = (code) => (code >= 500 ? 'error' : code >= 400 ? 'warn' : 'info');
const ids = (s) => ({ traceId: s ? s.traceId : '', spanId: s ? s.spanId : '' });
module.exports = { tracer, level, ids };
