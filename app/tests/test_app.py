import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent.parent))

from app import app  # noqa: E402


def client():
    app.testing = True
    return app.test_client()


def metric_value(body, name, **labels):
    """Read one metric's current value out of a /metrics text body. Metrics
    live on the process-global Prometheus registry, so tests read a before/after
    delta instead of an absolute count - other tests in this same run also
    increment these counters, and test order isn't guaranteed."""
    label_str = ",".join(f'{k}="{v}"' for k, v in labels.items())
    pattern = re.escape(f"{name}{{{label_str}}}") + r" ([\d.]+)"
    match = re.search(pattern, body)
    return float(match.group(1)) if match else 0.0


def test_index_returns_200():
    resp = client().get("/")
    assert resp.status_code == 200
    assert b"Hello from EKS" in resp.data


def test_health_returns_ok_json():
    resp = client().get("/health")
    assert resp.status_code == 200
    assert resp.get_json() == {"status": "ok"}


def test_version_returns_expected_fields():
    resp = client().get("/version")
    assert resp.status_code == 200
    body = resp.get_json()
    assert set(["version", "build_time", "pod", "server_time"]).issubset(body.keys())


def test_metrics_returns_prometheus_text_format():
    resp = client().get("/metrics")
    assert resp.status_code == 200
    assert resp.mimetype == "text/plain"


def test_metrics_counts_requests_by_route_and_status():
    c = client()
    before_health = metric_value(
        c.get("/metrics").data.decode(), "app_http_requests_total", method="GET", path="/health", status="200"
    )
    before_unmatched = metric_value(
        c.get("/metrics").data.decode(), "app_http_requests_total", method="GET", path="unmatched", status="404"
    )

    c.get("/health")
    c.get("/health")
    c.get("/does-not-exist")

    body = c.get("/metrics").data.decode()
    after_health = metric_value(body, "app_http_requests_total", method="GET", path="/health", status="200")
    # Unmatched routes are labeled "unmatched", never the raw URL - keeps
    # label cardinality bounded regardless of what a caller requests.
    after_unmatched = metric_value(body, "app_http_requests_total", method="GET", path="unmatched", status="404")

    assert after_health - before_health == 2
    assert after_unmatched - before_unmatched == 1
