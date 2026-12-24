import { useEffect, useState } from "react";
import { Link, useParams } from "react-router-dom";
import { api, rupees } from "../api.js";
import { AddToCart } from "./Shop.jsx";

const label = (key) => key.replace(/([A-Z])/g, " $1").replace(/^./, (c) => c.toUpperCase());

export default function ProductPage() {
  const { id } = useParams();
  const [p, setP] = useState(null);
  const [error, setError] = useState("");
  const [qty, setQty] = useState(1);

  useEffect(() => {
    api(`/api/products/${id}`).then(setP).catch((e) => setError(e.message));
  }, [id]);

  if (error) return <p className="msg err">{error}. <Link to="/">Back to shop</Link></p>;
  if (!p) return <p className="msg">Loading…</p>;

  const off = Math.round(((p.mrp - p.price) / p.mrp) * 100);
  return (
    <div className="product">
      <p className="crumbs">
        <Link to="/">Home</Link> › <Link to={`/?category=${encodeURIComponent(p.category)}`}>{p.category}</Link> › {p.name}
      </p>
      <div className="product-body">
        <div className="product-img" aria-hidden="true">{p.image}</div>
        <div>
          <p className="brand">{p.brand}</p>
          <h1>{p.name}</h1>
          <p className="rating">★ {p.rating} <span className="muted">({p.reviews} ratings)</span></p>
          <p className="price big">
            {rupees(p.price)} {off > 0 && <><s className="muted">{rupees(p.mrp)}</s> <span className="off">{off}% off</span></>}
          </p>
          <p>{p.description}</p>

          {Object.keys(p.attributes || {}).length > 0 && (
            <table className="specs">
              <tbody>
                {Object.entries(p.attributes).map(([k, v]) => (
                  <tr key={k}><th>{label(k)}</th><td>{Array.isArray(v) ? v.join(", ") : String(v)}</td></tr>
                ))}
              </tbody>
            </table>
          )}

          <p className={p.stock > 0 ? "stock" : "stock out"}>{p.stock > 0 ? `${p.stock} in stock` : "Out of stock"}</p>
          <div className="buy-row">
            <label>
              Qty{" "}
              <select value={qty} onChange={(e) => setQty(Number(e.target.value))}>
                {Array.from({ length: Math.min(10, Math.max(1, p.stock)) }, (_, i) => i + 1).map((n) => (
                  <option key={n} value={n}>{n}</option>
                ))}
              </select>
            </label>
            <AddToCart product={p} qty={qty} />
          </div>
          {p.tags?.length > 0 && (
            <p className="tags">{p.tags.map((t) => <Link key={t} to={`/?q=${encodeURIComponent(t)}`}>#{t}</Link>)}</p>
          )}
        </div>
      </div>
    </div>
  );
}
