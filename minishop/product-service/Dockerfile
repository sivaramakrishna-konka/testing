# product-service image (Node.js 22 on Alpine)
FROM node:22-alpine

WORKDIR /app

# Install dependencies first: this layer is cached until package.json changes,
# so editing only the code makes rebuilds fast.
COPY package.json ./
RUN npm install --omit=dev && npm cache clean --force

COPY src ./src

# Don't run as root: the node image ships a non-root user called "node".
USER node

ENV PORT=3000
EXPOSE 3000

# Docker marks the container unhealthy if /health stops answering.
HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=3 \
  CMD wget -qO- http://localhost:3000/health || exit 1

# OpenTelemetry tracing. --require loads the OTel auto-instrumentation BEFORE server.js, so it can
# wrap http, express and mongodb as they are loaded. No code changes needed for spans.
#   OTEL_SDK_DISABLED=true   the switch: off by default. Turn it on where the app is deployed with
#                            OTEL_SDK_DISABLED=false + OTEL_EXPORTER_OTLP_ENDPOINT=http://<collector>:4318
#   OTEL_NODE_ENABLED_INSTRUMENTATIONS   only the libraries we use (the default also traces fs, dns, net: noise)
#   OTEL_METRICS/LOGS_EXPORTER=none      metrics go to Prometheus, logs to Fluent Bit: OTel only sends traces
ENV OTEL_SDK_DISABLED=true \
    OTEL_SERVICE_NAME=product-service \
    OTEL_TRACES_EXPORTER=otlp \
    OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf \
    OTEL_METRICS_EXPORTER=none \
    OTEL_LOGS_EXPORTER=none \
    OTEL_NODE_ENABLED_INSTRUMENTATIONS=http,express,mongodb

CMD ["node", "--require", "@opentelemetry/auto-instrumentations-node/register", "src/server.js"]
