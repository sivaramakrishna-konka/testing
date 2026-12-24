import { useEffect, useState } from "react";
import { Link, useNavigate, useSearchParams } from "react-router-dom";
import { api, rupees } from "../api.js";
import { useAuth } from "../auth.jsx";
import { useCart } from "../cart.jsx";

// Home page: category menu on the left, search results / product grid on the right.
// Filters live in the URL (?q=...&category=...&sort=...), so results can be bookmarked and shared.
export default function Shop() {
  const [params, setParams] = useSearchParams();
  const q = params.get("q") || "";
  const category = params.get("category") || "";
  const sort = params.get("sort") || "relevance";

  const [categories, setCategories] = useState([]);
  const [products, setProducts] = useState([]);
  const [status, setStatus] = useState("loading");
  const [error, setError] = useState("");

  useEffect(() => {
    api("/api/products/categories").then(setCategories).catch(() => setCategories([]));
  }, []);

  useEffect(() => {
    setStatus("loading");
    const query = new URLSearchParams();
    if (q) query.set("q", q);
    if (category) query.set("category", category);
    if (sort) query.set("sort", sort);
    api(`/api/products?${query}`)
      .then((data) => { setProducts(data); setStatus("ok"); })
      .catch((err) => { setError(err.message); setStatus("error"); });
  }, [q, category, sort]);

  const update = (key, value) => {
    const next = new URLSearchParams(params);
    if (value) next.set(key, value);
    else next.delete(key);
    setParams(next);
  };

  const total = categories.reduce((n, c) => n + c.count, 0);

  return (
    <div className="shop">
      <aside className="sidebar" aria-label="Categories">
        <h2>Categories</h2>
        <ul>
          <li>
            <button className={!category ? "active" : ""} onClick={() => update("category", "")}>
              All products <span>{total}</span>
            </button>
          </li>
          {categories.map((c) => (
            <li key={c.name}>
              <button className={category === c.name ? "active" : ""} onClick={() => update("category", c.name)}>
                {c.name} <span>{c.count}</span>
              </button>
            </li>
          ))}
        </ul>
      </aside>

      <section className="results">
        <div className="results-bar">
          <p className="results-title">
            {q ? <>Results for “<strong>{q}</strong>”</> : category || "All products"}
            {status === "ok" && <span className="muted"> · {products.length} items</span>}
            {q && <button className="linkish" onClick={() => update("q", "")}>clear search</button>}
          </p>
          <label className="sort">
            Sort by{" "}
            <select value={sort} onChange={(e) => update("sort", e.target.value)}>
              <option value="relevance">Relevance</option>
              <option value="price_asc">Price: low to high</option>
              <option value="price_desc">Price: high to low</option>
              <option value="rating">Top rated</option>
              <option value="discount">Biggest discount</option>
              <option value="name">Name</option>
            </select>
          </label>
        </div>

        {status === "loading" && <p className="msg">Loading products…</p>}
        {status === "error" && <p className="msg err">Could not load products: {error}</p>}
        {status === "ok" && products.length === 0 && (
          <p className="msg">No products match. Try another word, or <button className="linkish" onClick={() => setParams({})}>see everything</button>.</p>
        )}
        {status === "ok" && products.length > 0 && (
          <ul className="grid">
            {products.map((p) => <ProductCard key={p.id} product={p} />)}
          </ul>
        )}
      </section>
    </div>
  );
}

export function ProductCard({ product: p }) {
  const off = Math.round(((p.mrp - p.price) / p.mrp) * 100);
  return (
    <li className="card">
      <Link to={`/product/${p.id}`} className="card-link">
        <div className="img" aria-hidden="true">{p.image}</div>
        <p className="brand">{p.brand}</p>
        <h3>{p.name}</h3>
        <p className="rating">★ {p.rating} <span className="muted">({p.reviews})</span></p>
        <p className="price">
          {rupees(p.price)} {off > 0 && <><s className="muted">{rupees(p.mrp)}</s> <span className="off">{off}% off</span></>}
        </p>
      </Link>
      <AddToCart product={p} />
    </li>
  );
}

export function AddToCart({ product, qty = 1 }) {
  const { user } = useAuth();
  const { add } = useCart();
  const navigate = useNavigate();
  const [state, setState] = useState("idle"); // idle | adding | added | error

  if (product.stock <= 0) return <button disabled>Out of stock</button>;

  const click = async () => {
    if (!user) return navigate("/login", { state: { from: `/product/${product.id}` } });
    setState("adding");
    try {
      await add(product, qty);
      setState("added");
      setTimeout(() => setState("idle"), 1500);
    } catch {
      setState("error");
    }
  };

  return (
    <button onClick={click} disabled={state === "adding"}>
      {{ idle: "Add to cart", adding: "Adding…", added: "Added ✓", error: "Failed, retry" }[state]}
    </button>
  );
}
