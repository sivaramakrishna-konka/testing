# payment-service and notification-worker share this image (different start commands in compose / k8s)
FROM python:3.13-slim

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app

COPY requirements.txt .
# opentelemetry-bootstrap looks at the installed libraries (fastapi, pika, ...) and installs the
# matching OTel instrumentation packages, e.g. opentelemetry-instrumentation-fastapi / -pika.
# PIP_NO_CACHE_DIR also covers the pip install that bootstrap runs.
ENV PIP_NO_CACHE_DIR=1
RUN pip install -r requirements.txt && opentelemetry-bootstrap -a install

COPY *.py ./
COPY data ./data

RUN useradd --system --uid 10001 app
USER app

EXPOSE 8000
HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=2)" || exit 1

# OpenTelemetry tracing. opentelemetry-instrument starts the program with the instrumentations
# loaded (FastAPI requests, pika publish/consume). No code changes needed for spans.
#   OTEL_SDK_DISABLED=true   the switch: off by default. Turn it on where the app is deployed with
#                            OTEL_SDK_DISABLED=false + OTEL_EXPORTER_OTLP_ENDPOINT=http://<collector>:4318
#   OTEL_SERVICE_NAME        notification-worker overrides it (same image, different service)
#   OTEL_METRICS/LOGS_EXPORTER=none      metrics go to Prometheus, logs to Fluent Bit: OTel only sends traces
ENV OTEL_SDK_DISABLED=true \
    OTEL_SERVICE_NAME=payment-service \
    OTEL_TRACES_EXPORTER=otlp \
    OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf \
    OTEL_METRICS_EXPORTER=none \
    OTEL_LOGS_EXPORTER=none

CMD ["opentelemetry-instrument", "uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8000", "--no-access-log"]
