# Stage 1: compile a static Go binary
FROM golang:1.27-alpine AS build
WORKDIR /src
COPY go.mod ./
COPY *.go ./
# go mod tidy writes go.sum (the laptop has no Go to do it). Later, keep go.sum in the repo
# and replace this with "go mod download" for reproducible builds.
RUN --mount=type=cache,target=/go/pkg/mod go mod tidy && \
    CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /cart-service .

# Stage 2: tiny runtime image (busybox wget is used by the healthcheck)
FROM alpine:3
RUN adduser -S -u 10001 app
COPY --from=build /cart-service /usr/local/bin/cart-service
USER app
EXPOSE 8083
HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -qO- http://127.0.0.1:8083/health >/dev/null || exit 1
# OpenTelemetry tracing. Go has no agent: the tracing code is compiled in (tracing.go, main.go).
#   OTEL_SDK_DISABLED=true   the switch: off by default. Turn it on where the app is deployed with
#                            OTEL_SDK_DISABLED=false + OTEL_EXPORTER_OTLP_ENDPOINT=http://<collector>:4318
#   cart-service only sends traces (OTLP/HTTP); metrics go to Prometheus, logs to Fluent Bit.
ENV OTEL_SDK_DISABLED=true \
    OTEL_SERVICE_NAME=cart-service \
    OTEL_TRACES_EXPORTER=otlp \
    OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf \
    OTEL_METRICS_EXPORTER=none \
    OTEL_LOGS_EXPORTER=none
ENTRYPOINT ["cart-service"]
