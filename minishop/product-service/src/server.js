// product-service: the MiniShop product catalogue (Node.js + MongoDB).
//
//   GET /health                          is the service up and can it reach MongoDB?
//   GET /api/products                    list, with optional filters:
//         ?q=earbuds                       search in name, brand, description, tags, category
//         ?category=Electronics            one category
//         ?sort=relevance|price_asc|price_desc|rating|discount|name
//   GET /api/products/categories         [{name, count}] for the category menu
//   GET /api/products/:id                one product
//
// Every product is returned with an "id" field (a copy of MongoDB's _id as a string).
//
// Settings (environment variables, see docker-compose.yml):
//   PORT       port to listen on (default 3000)
//   MONGO_URL  MongoDB connection string (default mongodb://localhost:27017)
//   MONGO_DB   database name (default minishop)

const express = require("express");
const { MongoClient, ObjectId } = require("mongodb");
const { SEED_VERSION, products: seedProducts } = require("./seed");

const PORT = Number(process.env.PORT || 3000);
const MONGO_URL = process.env.MONGO_URL || "mongodb://localhost:27017";
const MONGO_DB = process.env.MONGO_DB || "minishop";

// One JSON log line per event: easy to read with `docker logs` and easy for log tools later.
const log = (level, msg, extra = {}) =>
  console.log(JSON.stringify({ time: new Date().toISOString(), level, service: "product-service", msg, ...extra }));

const SORTS = {
  price_asc: { price: 1 },
  price_desc: { price: -1 },
  rating: { rating: -1, reviews: -1 },
  name: { name: 1 },
};

// "ear buds" -> /ear.*buds/i ; special regex characters are escaped so user input can't break the query
const toRegex = (q) =>
  new RegExp(q.trim().split(/\s+/).map((w) => w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join(".*"), "i");

const view = ({ _id, ...rest }) => ({ id: String(_id), ...rest });

async function seed(db) {
  const products = db.collection("products");
  const meta = db.collection("meta");
  const current = await meta.findOne({ _id: "seed" });
  if (current?.version === SEED_VERSION) return;

  // New or changed catalogue: replace the demo products, then remember the version.
  await products.deleteMany({});
  await products.insertMany(seedProducts.map((p) => ({ ...p, reviews: Math.round(p.rating * 37 + p.stock) })));
  await products.createIndex({ category: 1 });
  await meta.updateOne({ _id: "seed" }, { $set: { version: SEED_VERSION, at: new Date() } }, { upsert: true });
  log("info", "seeded demo products", { count: seedProducts.length, version: SEED_VERSION });
}

async function main() {
  const client = new MongoClient(MONGO_URL);
  await client.connect();
  const db = client.db(MONGO_DB);
  const products = db.collection("products");
  log("info", "connected to MongoDB", { db: MONGO_DB });
  await seed(db);

  const app = express();

  // Log every request: method, path, query, status and how long it took.
  app.use((req, res, next) => {
    const start = Date.now();
    res.on("finish", () => {
      if (req.path !== "/health") {
        log("info", "request", {
          method: req.method, path: req.path, query: req.query, status: res.statusCode,
          ms: Date.now() - start, requestId: req.get("X-Request-Id") || "-",
        });
      }
    });
    next();
  });

  app.get("/health", async (req, res) => {
    try {
      await db.command({ ping: 1 });
      res.json({ status: "ok" });
    } catch (err) {
      res.status(503).json({ status: "down", error: err.message });
    }
  });

  app.get("/api/products", async (req, res) => {
    const { q = "", category = "", sort = "relevance" } = req.query;
    const filter = {};
    if (category) filter.category = String(category);
    if (String(q).trim()) {
      const rx = toRegex(String(q));
      filter.$or = [{ name: rx }, { brand: rx }, { description: rx }, { tags: rx }, { category: rx }];
    }

    let list;
    if (sort === "discount") {
      list = await products.aggregate([
        { $match: filter },
        { $addFields: { discount: { $divide: [{ $subtract: ["$mrp", "$price"] }, "$mrp"] } } },
        { $sort: { discount: -1 } },
        { $project: { discount: 0 } },
      ]).toArray();
    } else {
      list = await products.find(filter).sort(SORTS[sort] || { category: 1, name: 1 }).toArray();
    }
    // "relevance" with a search term: matches in the product name first
    if (sort === "relevance" && String(q).trim()) {
      const rx = toRegex(String(q));
      list.sort((a, b) => Number(rx.test(b.name)) - Number(rx.test(a.name)));
    }
    res.json(list.map(view));
  });

  // Must be declared before /:id, otherwise "categories" would be taken as an id.
  app.get("/api/products/categories", async (req, res) => {
    const cats = await products.aggregate([
      { $group: { _id: "$category", count: { $sum: 1 } } },
      { $sort: { _id: 1 } },
    ]).toArray();
    res.json(cats.map((c) => ({ name: c._id, count: c.count })));
  });

  app.get("/api/products/:id", async (req, res) => {
    if (!ObjectId.isValid(req.params.id)) return res.status(400).json({ error: "invalid product id" });
    const product = await products.findOne({ _id: new ObjectId(req.params.id) });
    if (!product) return res.status(404).json({ error: "product not found" });
    res.json(view(product));
  });

  // Any error thrown above ends up here instead of crashing the process (Express 5 catches async errors).
  app.use((err, req, res, next) => {
    log("error", "request failed", { path: req.path, error: err.message });
    res.status(500).json({ error: "internal error" });
  });

  const server = app.listen(PORT, () => log("info", "listening", { port: PORT }));

  // `docker stop` sends SIGTERM: finish open requests, close MongoDB, then exit.
  process.on("SIGTERM", () => {
    log("info", "SIGTERM received, shutting down");
    server.close(() => client.close().then(() => process.exit(0)));
  });
}

main().catch((err) => {
  log("error", "startup failed", { error: err.message });
  process.exit(1);
});
