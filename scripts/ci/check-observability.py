"""CI only, after the smoke test: the booking it made must be one connected trace across all four
languages, its logs must be in Loki under the same trace ID, and P95 metrics must reach Prometheus."""
import json
import sys
import time
import urllib.parse
import urllib.request

LOKI, TEMPO, PROM = "http://localhost:3100", "http://localhost:3200", "http://localhost:9090"


def get(base, path, **q):
    with urllib.request.urlopen(f"{base}{path}?{urllib.parse.urlencode(q)}", timeout=15) as r:
        return json.load(r)


def until(what, fn, seconds=120):
    end, last = time.time() + seconds, None
    while time.time() < end:
        try:
            last = fn()
            if last:
                return last
        except Exception as e:  # noqa: BLE001
            last = e
        time.sleep(2)
    sys.exit(f"✘ {what} (last result: {last!r})")


def check(ok, text):
    print(("  ✔ " if ok else "  ✘ ") + text)
    if not ok:
        sys.exit(1)


query = '{ resource.service.name="booking" && name="POST /api/booking/book" && span.http.response.status_code=201 }'
found = until("no booking trace in Tempo", lambda: get(TEMPO, "/api/search", q=query, limit=5).get("traces"))
trace_id = found[0]["traceID"].zfill(32)


def load():
    raw = get(TEMPO, f"/api/traces/{trace_id}")
    spans, services, languages = [], set(), set()
    for b in raw.get("batches") or raw.get("resourceSpans"):
        a = {x["key"]: x["value"].get("stringValue") for x in b["resource"]["attributes"]}
        services.add(a["service.name"])
        languages.add(a["telemetry.sdk.language"])
        spans += [s for sc in b["scopeSpans"] for s in sc["spans"]]
    ids = {s["spanId"] for s in spans}
    roots = [s["name"] for s in spans if not s.get("parentSpanId")]
    orphans = [s["name"] for s in spans if s.get("parentSpanId") and s["parentSpanId"] not in ids]
    return (raw, spans, services, languages, roots, orphans) if len(roots) == 1 and not orphans and len(languages) == 4 else None


raw, spans, services, languages, roots, orphans = until("booking trace is not one connected tree in four languages", load)
check(True, f"one connected trace: {len(spans)} spans, {len(services)} services, {sorted(languages)}, root {roots[0]!r}")
check("token=" not in json.dumps(raw), "no login token in the trace")


def lines():
    res = get(LOKI, "/loki/api/v1/query_range", query=f'{{namespace="railshack"}} |= "{trace_id}"', limit=500)["data"]["result"]
    return res if {s["stream"]["app"] for s in res} >= services else None


res = until("not every service in the trace has a log line in Loki", lines)
check(all(s["stream"].get("level") and s["stream"].get("trace_id") == trace_id for s in res), f"logs of all {len(services)} services found by trace ID, with level")
noise = get(LOKI, "/loki/api/v1/query_range", query='{namespace="railshack"} |~ "/api/[a-z-]+/info"', limit=5)["data"]["result"]
check(not noise, "health-sweep noise is dropped")
p95 = 'histogram_quantile(0.95, sum by (le, service) (traces_spanmetrics_latency_bucket{span_kind="SPAN_KIND_SERVER"}))'
got = until("no span metrics in Prometheus", lambda: get(PROM, "/api/v1/query", query=p95)["data"]["result"])
check(any(r["metric"].get("service") == "booking" for r in got), f"P95 latency for {len(got)} services in Prometheus")
check(bool(until("no service graph", lambda: get(PROM, "/api/v1/query", query="traces_service_graph_request_total")["data"]["result"])), "service map metrics")
now = int(time.time())
check(bool(until("TraceQL metrics (Traces Drilldown)", lambda: get(TEMPO, "/api/metrics/query_range", q="{ } | rate()", start=now - 900, end=int(time.time()), step="30s").get("series"))), "TraceQL metrics for Traces Drilldown")
print("🎉 logs and traces work end to end")
