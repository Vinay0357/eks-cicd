import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent.parent))

from app import app  # noqa: E402


def client():
    app.testing = True
    return app.test_client()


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
