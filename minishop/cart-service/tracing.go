// OpenTelemetry tracing for cart-service.
//
// Go has no agent like Java (-javaagent), Node (--require) or Python (opentelemetry-instrument):
// a Go program is one compiled binary, so the tracing code has to be built into it. Three parts:
//
//  1. setupTracing    the SDK: where spans go (OTLP exporter), how they are batched, our service name
//  2. otelhttp        (in main.go) one span per incoming request, continuing the caller's trace
//  3. instrumentRedis one child span per Redis command (HGETALL, HSET, ...)
//
// Configured only by the standard OTEL_* environment variables, like the other services:
//
//	OTEL_SDK_DISABLED=true            off (the Dockerfile default): nothing is set up, nothing is sent
//	OTEL_SERVICE_NAME=cart-service    name shown in Jaeger
//	OTEL_EXPORTER_OTLP_ENDPOINT       collector address, e.g. http://otel-collector.tracing:4318
//	OTEL_RESOURCE_ATTRIBUTES          extra labels, e.g. deployment.environment=kind
package main

import (
	"context"
	"net/http"
	"os"
	"strings"

	"github.com/redis/go-redis/extra/redisotel/v9"
	"github.com/redis/go-redis/v9"
	"go.opentelemetry.io/otel"
	"go.opentelemetry.io/otel/attribute"
	"go.opentelemetry.io/otel/exporters/otlp/otlptrace/otlptracehttp"
	"go.opentelemetry.io/otel/propagation"
	"go.opentelemetry.io/otel/sdk/resource"
	sdktrace "go.opentelemetry.io/otel/sdk/trace"
	"go.opentelemetry.io/otel/trace"
)

// setupTracing installs the global tracer provider and returns a function that flushes the
// spans still in memory; call it on shutdown. When OTEL_SDK_DISABLED=true it does nothing:
// the global provider stays OpenTelemetry's built-in no-op one, so otelhttp and redisotel
// still run but record nothing (very cheap).
func setupTracing(ctx context.Context) (shutdown func(context.Context) error, err error) {
	noop := func(context.Context) error { return nil }
	if strings.EqualFold(os.Getenv("OTEL_SDK_DISABLED"), "true") {
		return noop, nil
	}

	// Exporter: sends spans to the collector over OTLP/HTTP (port 4318).
	// Reads OTEL_EXPORTER_OTLP_ENDPOINT itself; it doesn't connect until the first batch.
	exporter, err := otlptracehttp.New(ctx)
	if err != nil {
		return noop, err
	}

	// Resource: who sends these spans. OTEL_SERVICE_NAME + OTEL_RESOURCE_ATTRIBUTES from the env,
	// plus the SDK's own name and version.
	res, err := resource.New(ctx, resource.WithFromEnv(), resource.WithTelemetrySDK())
	if err != nil {
		return noop, err
	}

	// Batcher: spans are queued and sent in groups in the background, never on the request path.
	tp := sdktrace.NewTracerProvider(sdktrace.WithBatcher(exporter), sdktrace.WithResource(res))
	otel.SetTracerProvider(tp)

	// Propagator: read the W3C "traceparent" header that order-service / the gateway send, so our
	// spans join THEIR trace instead of starting a new one.
	otel.SetTextMapPropagator(propagation.NewCompositeTextMapPropagator(
		propagation.TraceContext{}, propagation.Baggage{}))

	return tp.Shutdown, nil
}

// instrumentRedis adds a span for every Redis command, as a child of the request's span.
// Call it after setupTracing. Not traced: PING (the health check runs it every few seconds and
// would start a new trace each time) and AUTH (carries the password).
func instrumentRedis(rdb *redis.Client) error {
	return redisotel.InstrumentTracing(rdb, redisotel.WithCommandFilter(func(cmd redis.Cmder) bool {
		return strings.EqualFold(cmd.Name(), "ping") || redisotel.DefaultCommandFilter(cmd)
	}))
}

// withRoute names the request's span after its route, e.g. "PUT /api/cart/items/{id}" instead of
// one span name per product id, and sets the standard http.route attribute.
func withRoute(pattern string, h http.HandlerFunc) http.HandlerFunc {
	_, path, _ := strings.Cut(pattern, " ") // "PUT /api/cart/items/{id}" -> "/api/cart/items/{id}"
	return func(w http.ResponseWriter, r *http.Request) {
		span := trace.SpanFromContext(r.Context())
		span.SetName(pattern)
		span.SetAttributes(attribute.String("http.route", path))
		h(w, r)
	}
}
