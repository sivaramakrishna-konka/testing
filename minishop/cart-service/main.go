// cart-service: each user's shopping cart, kept in Redis.
//
// Redis layout: one hash per user
//
//	key   cart:<userId>      (expires 7 days after the last change)
//	field <productId>        value: JSON {"productId","name","price","image","qty"}
//
// The user id comes from the X-User-Id header set by the gateway after it checked the JWT.
// Name, price and image are a display copy; order-service re-reads the real price at checkout.
//
//	GET    /api/cart                 the cart with count and total
//	POST   /api/cart/items           add {productId,name,price,image,qty}; adds to the qty if present
//	PUT    /api/cart/items/{id}      set qty {qty}; 0 removes the line
//	DELETE /api/cart/items/{id}      remove one line
//	DELETE /api/cart                 empty the cart (order-service calls this after payment)
//	GET    /health
//
// Tracing (OpenTelemetry): see tracing.go. Off unless OTEL_SDK_DISABLED=false.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"sort"
	"syscall"
	"time"

	"github.com/redis/go-redis/v9"
	"go.opentelemetry.io/contrib/instrumentation/net/http/otelhttp"
	"go.opentelemetry.io/otel/attribute"
	"go.opentelemetry.io/otel/trace"
)

const cartTTL = 7 * 24 * time.Hour

type Item struct {
	ProductID string  `json:"productId"`
	Name      string  `json:"name"`
	Price     float64 `json:"price"`
	Image     string  `json:"image"`
	Qty       int     `json:"qty"`
}

type Cart struct {
	Items []Item  `json:"items"`
	Count int     `json:"count"`
	Total float64 `json:"total"`
}

type server struct {
	rdb *redis.Client
}

func main() {
	// JSON logs on stdout, like the other services
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil)).With("service", "cart-service"))

	// Tracing first, so the Redis client and the HTTP server below use it. A tracing problem is
	// logged but never stops the shop.
	shutdownTracing, err := setupTracing(context.Background())
	if err != nil {
		slog.Error("tracing setup failed, continuing without it", "error", err)
	}

	addr := env("REDIS_ADDR", "localhost:6379")
	rdb := redis.NewClient(&redis.Options{Addr: addr, Password: os.Getenv("REDIS_PASSWORD")})
	if err := instrumentRedis(rdb); err != nil {
		slog.Error("redis tracing failed, continuing without it", "error", err)
	}
	s := &server{rdb: rdb}

	// withRoute (tracing.go) names each request's span after its route
	mux := http.NewServeMux()
	route := func(pattern string, h http.HandlerFunc) { mux.HandleFunc(pattern, withRoute(pattern, h)) }
	route("GET /health", s.health)
	route("GET /api/cart", s.withUser(s.getCart))
	route("POST /api/cart/items", s.withUser(s.addItem))
	route("PUT /api/cart/items/{id}", s.withUser(s.setQty))
	route("DELETE /api/cart/items/{id}", s.withUser(s.removeItem))
	route("DELETE /api/cart", s.withUser(s.clear))

	// Outermost wrapper: otelhttp starts one span per request (continuing the caller's trace from
	// the traceparent header) and puts it in the request context, so logRequests, the handlers and
	// the Redis calls inside all see it. Health checks are not traced.
	handler := otelhttp.NewHandler(logRequests(mux), "cart-service",
		otelhttp.WithFilter(func(r *http.Request) bool { return r.URL.Path != "/health" }))

	port := env("PORT", "8083")
	srv := &http.Server{Addr: ":" + port, Handler: handler, ReadHeaderTimeout: 5 * time.Second}

	go func() {
		slog.Info("listening", "port", port, "redis", addr)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			slog.Error("server failed", "error", err)
			os.Exit(1)
		}
	}()

	// docker stop sends SIGTERM: finish open requests, then exit
	stop := make(chan os.Signal, 1)
	signal.Notify(stop, syscall.SIGTERM, syscall.SIGINT)
	<-stop
	slog.Info("shutting down")
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	_ = srv.Shutdown(ctx)
	_ = shutdownTracing(ctx) // send the spans still waiting in the batch
	_ = rdb.Close()
}

func env(key, def string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return def
}

// ---------- handlers ----------

type userHandler func(w http.ResponseWriter, r *http.Request, key string)

// withUser rejects requests without X-User-Id and passes the Redis key for that user.
func (s *server) withUser(h userHandler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		uid := r.Header.Get("X-User-Id")
		if uid == "" {
			writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "login required"})
			return
		}
		// lets you search Jaeger for one user's requests: app.user_id=<id>
		trace.SpanFromContext(r.Context()).SetAttributes(attribute.String("app.user_id", uid))
		h(w, r, "cart:"+uid)
	}
}

func (s *server) health(w http.ResponseWriter, r *http.Request) {
	if err := s.rdb.Ping(r.Context()).Err(); err != nil {
		writeJSON(w, http.StatusServiceUnavailable, map[string]string{"status": "down", "error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
}

func (s *server) getCart(w http.ResponseWriter, r *http.Request, key string) {
	cart, err := s.load(r.Context(), key)
	if err != nil {
		redisError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, cart)
}

func (s *server) addItem(w http.ResponseWriter, r *http.Request, key string) {
	var in Item
	if err := json.NewDecoder(r.Body).Decode(&in); err != nil || in.ProductID == "" {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "productId is required"})
		return
	}
	if in.Qty <= 0 {
		in.Qty = 1
	}
	ctx := r.Context()
	if raw, err := s.rdb.HGet(ctx, key, in.ProductID).Result(); err == nil {
		var cur Item
		if json.Unmarshal([]byte(raw), &cur) == nil {
			in.Qty += cur.Qty
		}
	} else if !errors.Is(err, redis.Nil) {
		redisError(w, err)
		return
	}
	if in.Qty > 10 {
		in.Qty = 10 // max 10 of one product per order
	}
	if err := s.save(ctx, key, in); err != nil {
		redisError(w, err)
		return
	}
	s.getCart(w, r, key)
}

func (s *server) setQty(w http.ResponseWriter, r *http.Request, key string) {
	id := r.PathValue("id")
	var in struct {
		Qty int `json:"qty"`
	}
	if err := json.NewDecoder(r.Body).Decode(&in); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "qty is required"})
		return
	}
	ctx := r.Context()
	if in.Qty <= 0 {
		s.removeItem(w, r, key)
		return
	}
	raw, err := s.rdb.HGet(ctx, key, id).Result()
	if errors.Is(err, redis.Nil) {
		writeJSON(w, http.StatusNotFound, map[string]string{"error": "item not in cart"})
		return
	} else if err != nil {
		redisError(w, err)
		return
	}
	var item Item
	_ = json.Unmarshal([]byte(raw), &item)
	item.Qty = min(in.Qty, 10)
	if err := s.save(ctx, key, item); err != nil {
		redisError(w, err)
		return
	}
	s.getCart(w, r, key)
}

func (s *server) removeItem(w http.ResponseWriter, r *http.Request, key string) {
	if err := s.rdb.HDel(r.Context(), key, r.PathValue("id")).Err(); err != nil {
		redisError(w, err)
		return
	}
	s.getCart(w, r, key)
}

func (s *server) clear(w http.ResponseWriter, r *http.Request, key string) {
	if err := s.rdb.Del(r.Context(), key).Err(); err != nil {
		redisError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, Cart{Items: []Item{}})
}

// ---------- Redis ----------

func (s *server) load(ctx context.Context, key string) (Cart, error) {
	fields, err := s.rdb.HGetAll(ctx, key).Result()
	if err != nil {
		return Cart{}, err
	}
	cart := Cart{Items: []Item{}}
	for _, raw := range fields {
		var it Item
		if json.Unmarshal([]byte(raw), &it) == nil {
			cart.Items = append(cart.Items, it)
			cart.Count += it.Qty
			cart.Total += it.Price * float64(it.Qty)
		}
	}
	sort.Slice(cart.Items, func(i, j int) bool { return cart.Items[i].Name < cart.Items[j].Name })
	return cart, nil
}

func (s *server) save(ctx context.Context, key string, it Item) error {
	b, _ := json.Marshal(it)
	pipe := s.rdb.TxPipeline()
	pipe.HSet(ctx, key, it.ProductID, b)
	pipe.Expire(ctx, key, cartTTL)
	_, err := pipe.Exec(ctx)
	return err
}

// ---------- helpers ----------

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func redisError(w http.ResponseWriter, err error) {
	slog.Error("redis error", "error", err)
	writeJSON(w, http.StatusServiceUnavailable, map[string]string{"error": "cart storage unavailable"})
}

type statusRecorder struct {
	http.ResponseWriter
	status int
}

func (r *statusRecorder) WriteHeader(code int) {
	r.status = code
	r.ResponseWriter.WriteHeader(code)
}

// logRequests writes one JSON line per request (health checks skipped), with the trace_id when tracing is on.
func logRequests(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rec := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		next.ServeHTTP(rec, r)
		if r.URL.Path != "/health" {
			fields := []any{"method", r.Method, "path", r.URL.Path, "status", rec.status,
				"ms", time.Since(start).Milliseconds(), "user", r.Header.Get("X-User-Id"),
				"requestId", r.Header.Get("X-Request-Id")}
			// trace_id joins this log line to its trace in Jaeger (only when tracing is on)
			if sc := trace.SpanContextFromContext(r.Context()); sc.IsValid() {
				fields = append(fields, "trace_id", sc.TraceID().String(), "span_id", sc.SpanID().String())
			}
			slog.Info("request", fields...)
		}
	})
}
