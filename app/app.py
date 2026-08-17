"""
Minimal Flask app - just enough to prove the whole path works: GitHub -> CodePipeline
-> CodeBuild -> ECR -> EKS -> ALB -> you, in a browser.

Endpoints:
  GET /         human-readable page showing which build/version is currently serving
  GET /health   liveness/readiness probe target (used by the k8s Deployment + ALB target group)
  GET /version  same info as / but as JSON, handy for `curl`/CI checks
  GET /metrics  Prometheus scrape target (see k8s/deployment.yaml's prometheus.io/scrape
                 annotation and infra/monitoring-prometheus.tf's kubernetes-pods job -
                 that's what picks this endpoint up automatically, no config on the
                 Prometheus side needed per-app)
"""

import os
import socket
import time
from datetime import datetime, timezone

from flask import Flask, Response, g, jsonify, request
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

app = Flask(__name__)

# Request count and latency, labeled by path/method/status - the two metrics
# almost every "is the app healthy" Grafana panel and alert ends up built on.
# Cardinality is bounded on purpose: `request.path` is the route template
# Flask matched (e.g. "/version"), never a raw URL with user-supplied IDs in
# it, which is what keeps this safe to label by path at all.
REQUEST_COUNT = Counter(
    "app_http_requests_total",
    "Total HTTP requests received",
    ["method", "path", "status"],
)
REQUEST_LATENCY = Histogram(
    "app_http_request_duration_seconds",
    "HTTP request latency in seconds",
    ["method", "path"],
)


@app.before_request
def _start_timer():
    g._start_time = time.perf_counter()


@app.after_request
def _record_metrics(response):
    # Skip the metrics endpoint itself - scraping it shouldn't inflate its own counters.
    if request.path != "/metrics":
        duration = time.perf_counter() - g.get("_start_time", time.perf_counter())
        # Use the matched route template, never the raw URL - an unmatched
        # request (a 404 on some arbitrary path) would otherwise let a caller
        # generate unbounded label cardinality just by hitting random URLs.
        path = request.url_rule.rule if request.url_rule else "unmatched"
        REQUEST_COUNT.labels(request.method, path, response.status_code).inc()
        REQUEST_LATENCY.labels(request.method, path).observe(duration)
    return response

# Populated by the CI/CD pipeline at build time (see buildspec/buildspec-build.yml,
# which passes --build-arg IMAGE_TAG=$CODEBUILD_RESOLVED_SOURCE_VERSION to `docker build`).
# Defaults below are just for running locally / docker run without those build args.
APP_VERSION = os.environ.get("APP_VERSION", "local-dev")
BUILD_TIME = os.environ.get("BUILD_TIME", "unknown")


@app.get("/")
def index():
    return (
        "<h1>Hello from EKS 👋</h1>"
        f"<p>Serving pod: <b>{socket.gethostname()}</b></p>"
        f"<p>App version: <b>{APP_VERSION}</b></p>"
        f"<p>Built at: <b>{BUILD_TIME}</b></p>"
        f"<p>Server time: <b>{datetime.now(timezone.utc).isoformat()}</b></p>"
    )


@app.get("/health")
def health():
    """Kept intentionally trivial - readinessProbe/livenessProbe and the ALB
    target group health check all hit this. Add real dependency checks
    (DB connection, etc) here if/when this app actually has dependencies."""
    return jsonify(status="ok"), 200


@app.get("/version")
def version():
    return jsonify(
        version=APP_VERSION,
        build_time=BUILD_TIME,
        pod=socket.gethostname(),
        server_time=datetime.now(timezone.utc).isoformat(),
    )


@app.get("/metrics")
def metrics():
    return Response(generate_latest(), mimetype=CONTENT_TYPE_LATEST)


if __name__ == "__main__":
    # Debug/reload off on purpose - this is what actually runs in the container.
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", 8080)))
