# Day 1 — Systems, requests and why things break

**Why this chapter:** observability is about watching a *system* serve *requests*. Before we can talk
about watching, we need the words for what is being watched.

---

## 1. Client and server

- A **server** is a program that waits and answers. (Also used for the machine it runs on.)
- A **client** is whoever asks: your browser, a mobile app, or *another server*.
- They talk over the **network**, usually with **HTTP**, the language of the web.

```
   client (browser)                     server (MiniShop)
        │ ── request:  "GET /api/products" ──►  │
        │                                        │  works...
        │ ◄── response: 200 OK + product list ── │
```

## 2. Request and response

- A **request** = one question from the client: *"give me the product list"*, *"add item 5 to my cart"*.
- A **response** = the answer. It always has a **status code** saying how it went.

### HTTP status codes (learn the families, not every number)

| Family | Meaning | Examples | Whose fault |
|---|---|---|---|
| **2xx** | success | 200 OK, 201 Created | nobody |
| **3xx** | go somewhere else | 301, 302 redirect | nobody |
| **4xx** | the client asked wrongly | 400 bad input, 401 not logged in, 403 forbidden, 404 not found, 429 too many requests | usually the client |
| **5xx** | the server failed | 500 internal error, 502 bad gateway, 503 unavailable, 504 timeout | **us** |

Rule: **5xx errors are ours to fix.** A rise in 5xx is one of the most important things we watch.

## 3. Three numbers that describe any request flow

| Word | Meaning | Hospital picture | MiniShop example |
|---|---|---|---|
| **Throughput** (traffic, load) | how many requests per unit of time, e.g. **requests per second (req/s, RPS)** | patients arriving per hour | 50 req/s on the product page |
| **Latency** (response time, duration) | how long one request takes, in milliseconds (ms) | waiting time per patient | product list answers in 120 ms |
| **Error rate** | what share of requests fail | patients sent home untreated | 2% of checkouts return 500 |

1 second = 1000 milliseconds. Under ~200 ms feels instant to a user; over ~1 s feels slow; over ~3 s users leave.

## 4. From one program to many: monolith vs microservices

- **Monolith**: the whole application is one program. One place to look when it breaks.
- **Microservices**: the application is split into many small programs, each doing one job, talking
  over the network. MiniShop is microservices:

```
browser → frontend → gateway ─┬→ user-service    → MySQL
                              ├→ product-service → MongoDB
                              ├→ cart-service    → Redis
                              ├→ order-service   → PostgreSQL → RabbitMQ → notification-worker
                              └→ payment-service
```

- A system made of many parts on a network is a **distributed system**.

## 5. Why distributed systems are hard to debug

One click on "Place order" becomes **many** requests inside:

```
browser → gateway → order-service → cart-service    (read the cart)
                                  → product-service (check price, stock)
                                  → payment-service (charge the card)
                                  → PostgreSQL      (save the order)
                                  → RabbitMQ        (tell notification-worker)
```

If the user sees an error, *any* of these could be the cause. You can't attach a debugger to a
running shop with real customers. You can only **look at what each part reports about itself**.
That is the whole reason observability exists.

Things that go wrong in such systems:
- a service **crashes** or restarts
- a service is **slow** (waiting on a database, out of memory, too much traffic)
- a **dependency** is down (the database, the queue, an external bank API)
- a **bad deploy**: the new version has a bug
- the **machine** runs out of CPU, memory or disk
- the **network** between two parts drops or delays messages

## 6. Dependencies, upstream and downstream

- A **dependency** is something a service needs: order-service *depends on* payment-service and PostgreSQL.
- When a dependency fails, the services *using* it fail too. This is a **cascading failure**: one broken
  part makes others look broken. Good troubleshooting finds the **first** broken part.

---

## Say it in your own words

1. What is the difference between a client and a server? Can a server also be a client?
2. A request returns 503. Is that our problem or the user's? And 404?
3. Explain throughput, latency and error rate with a restaurant example.
4. Why is a microservice system harder to debug than a monolith?
5. payment-service is down and order-service returns errors. Which one is the real problem?

## Words you learned

client, server, HTTP, request, response, status code (2xx/3xx/4xx/5xx), throughput, requests per second,
latency, millisecond, error rate, monolith, microservices, distributed system, dependency, cascading failure
