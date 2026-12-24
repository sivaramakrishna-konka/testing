import { Link, useNavigate } from "react-router-dom";
import { rupees } from "../api.js";
import { useCart } from "../cart.jsx";

export default function CartPage() {
  const { cart, setQty, remove } = useCart();
  const navigate = useNavigate();

  if (cart.items.length === 0) {
    return (
      <div className="panel narrow">
        <h1>Your cart is empty</h1>
        <p><Link to="/">Continue shopping</Link></p>
      </div>
    );
  }

  return (
    <div className="cart-page">
      <section className="panel">
        <h1>Cart ({cart.count} items)</h1>
        <ul className="lines">
          {cart.items.map((it) => (
            <li key={it.productId} className="line">
              <span className="line-img" aria-hidden="true">{it.image}</span>
              <div className="line-main">
                <Link to={`/product/${it.productId}`}>{it.name}</Link>
                <p className="muted">{rupees(it.price)} each</p>
              </div>
              <div className="qty">
                <button aria-label={`One less ${it.name}`} onClick={() => setQty(it.productId, it.qty - 1)}>−</button>
                <span>{it.qty}</span>
                <button aria-label={`One more ${it.name}`} onClick={() => setQty(it.productId, it.qty + 1)} disabled={it.qty >= 10}>+</button>
              </div>
              <strong className="line-total">{rupees(it.price * it.qty)}</strong>
              <button className="linkish" onClick={() => remove(it.productId)}>Remove</button>
            </li>
          ))}
        </ul>
      </section>
      <aside className="panel summary">
        <h2>Summary</h2>
        <p className="row"><span>Items</span><span>{rupees(cart.total)}</span></p>
        <p className="row"><span>Delivery</span><span className="free">FREE</span></p>
        <p className="row total"><span>Total</span><span>{rupees(cart.total)}</span></p>
        <button className="primary" onClick={() => navigate("/checkout")}>Proceed to checkout</button>
      </aside>
    </div>
  );
}
