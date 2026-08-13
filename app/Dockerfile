# syntax=docker/dockerfile:1

# ---- build stage: install deps into a venv, kept separate so the final image
#      doesn't carry pip's cache / build tools ----
FROM python:3.12-slim AS build

WORKDIR /app
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# ---- final stage: minimal runtime image, non-root user ----
FROM python:3.12-slim

RUN addgroup --system app && adduser --system --ingroup app app
WORKDIR /app

COPY --from=build /opt/venv /opt/venv
COPY app.py .

ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PORT=8080

# Set by the CI/CD build (see buildspec/buildspec-build.yml) so /version and the
# index page show exactly which commit/build produced the image currently running.
ARG APP_VERSION=local-dev
ARG BUILD_TIME=unknown
ENV APP_VERSION=${APP_VERSION} \
    BUILD_TIME=${BUILD_TIME}

USER app
EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD python -c "import urllib.request,sys; sys.exit(0) if urllib.request.urlopen('http://127.0.0.1:8080/health').status==200 else sys.exit(1)"

CMD ["gunicorn", "--bind", "0.0.0.0:8080", "--workers", "2", "--access-logfile", "-", "app:app"]
