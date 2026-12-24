# Stage 1: compile with Maven. The cache mount keeps ~/.m2 between builds,
# so dependencies are downloaded once, not on every build.
FROM maven:3.9-eclipse-temurin-25 AS build
WORKDIR /src
COPY pom.xml .
COPY src ./src
RUN --mount=type=cache,target=/root/.m2 mvn -B -q package -DskipTests

# Stage 2: only the JRE and the jar
FROM eclipse-temurin:25-jre-alpine
RUN addgroup -S app && adduser -S app -G app
WORKDIR /app
COPY --from=build /src/target/app.jar app.jar
# OpenTelemetry Java agent: pinned version, and the build fails if the download's SHA-256 differs.
# Upgrade: change both lines (sha256sum of the new opentelemetry-javaagent.jar from the GitHub release).
ARG OTEL_AGENT_VERSION=2.34.0
ADD --chmod=644 --checksum=sha256:da44154cea128257779c8a782b9651fd7c0c6aa177cd3810f9a867ac8509555d \
    https://github.com/open-telemetry/opentelemetry-java-instrumentation/releases/download/v${OTEL_AGENT_VERSION}/opentelemetry-javaagent.jar \
    /app/opentelemetry-javaagent.jar
USER app
EXPOSE 8082
# The JVM sizes its heap from the container memory limit (mem_limit in compose)
ENV JAVA_OPTS="-XX:MaxRAMPercentage=75 -XX:+ExitOnOutOfMemoryError"
HEALTHCHECK --interval=15s --timeout=3s --start-period=60s --retries=5 \
  CMD wget -qO- http://127.0.0.1:8082/actuator/health >/dev/null || exit 1
# OpenTelemetry tracing. -javaagent loads the agent before the app, so it can trace incoming and
# outgoing HTTP, JDBC, RabbitMQ, ... with no code changes.
#   OTEL_SDK_DISABLED=true   the switch: off by default. Turn it on where the app is deployed with
#                            OTEL_SDK_DISABLED=false + OTEL_EXPORTER_OTLP_ENDPOINT=http://<collector>:4318
#   OTEL_METRICS/LOGS_EXPORTER=none      metrics go to Prometheus, logs to Fluent Bit: OTel only sends traces
ENV OTEL_SDK_DISABLED=true \
    OTEL_SERVICE_NAME=order-service \
    OTEL_TRACES_EXPORTER=otlp \
    OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf \
    OTEL_METRICS_EXPORTER=none \
    OTEL_LOGS_EXPORTER=none
ENTRYPOINT ["sh", "-c", "exec java -javaagent:/app/opentelemetry-javaagent.jar $JAVA_OPTS -jar /app/app.jar"]
