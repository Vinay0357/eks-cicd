"""
Minimal Flask app - just enough to prove the whole path works: GitHub -> CodePipeline
-> CodeBuild -> ECR -> EKS -> ALB -> you, in a browser.

Endpoints:
  GET /         human-readable page showing which build/version is currently serving
  GET /health   liveness/readiness probe target (used by the k8s Deployment + ALB target group)
  GET /version  same info as / but as JSON, handy for `curl`/CI checks
"""

import os
import socket
from datetime import datetime, timezone

from flask import Flask, jsonify

app = Flask(__name__)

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


if __name__ == "__main__":
    # Debug/reload off on purpose - this is what actually runs in the container.
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", 8080)))
