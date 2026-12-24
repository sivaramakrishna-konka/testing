import { useEffect, useState } from "react";
import { Link, useSearchParams } from "react-router-dom";
import { api, rupees } from "../api.js";

const STATUS = { PAID: "Paid", PAYMENT_FAILED: "Payment failed", PENDING_PAYMENT: "Pending" };

export default function Orders() {
  const [params] = useSearchParams();
  const placed = params.get("placed");
  const [orders, setOrders] = useState(null);
  const [error, setError] = useState("");

  useEffect(() => {
    api("/api/orders").then(setOrders).catch((e) => setError(e.message));
  }, []);

  if (error) return <p className="msg err">Could not load orders: {error}</p>;
  if (!orders) return <p className="msg">Loading orders…</p>;

  return (
    <div className="orders">
      {placed && (
        <div className="success" role="status">
          <strong>🎉 Order #{placed} placed!</strong> A confirmation email is on its way (check the notification-worker log).
        </div>
      )}
      <h1>My orders</h1>
      {orders.length === 0 && <p className="msg">No orders yet. <Link to="/">Start shopping</Link></p>}
      {orders.map((o) => (
        <article key={o.id} className={`panel order ${String(o.id) === placed ? "highlight" : ""}`}>
          <header className="order-head">
            <div>
              <strong>Order #{o.id}</strong>
              <span className="muted"> · {new Date(o.createdAt).toLocaleString("en-IN")}</span>
            </div>
            <span className={`status s-${o.status}`}>{STATUS[o.status] || o.status}</span>
          </header>
          <ul className="mini-lines">
            {o.items.map((it) => (
              <li key={it.productId}><span>{it.image} {it.name} × {it.qty}</span><span>{rupees(it.price * it.qty)}</span></li>
            ))}
          </ul>
          <p className="row total"><span>Total</span><span>{rupees(o.total)}</span></p>
          <p className="muted small">
            Ship to {o.address.fullName}, {[o.address.line1, o.address.place, o.address.city, o.address.state, o.address.pincode, o.address.country].filter(Boolean).join(", ")}
            <br />
            {o.cardBrand && <>Paid with {o.cardBrand} •••• {o.cardLast4}</>}
            {o.paymentTxn && <> · {o.paymentTxn}</>}
            {o.failureReason && <span className="err"> · {o.failureReason}</span>}
          </p>
        </article>
      ))}
    </div>
  );
}
