import { useEffect, useState } from "react";
import { Link, useNavigate } from "react-router-dom";
import { api, rupees } from "../api.js";
import { useAuth } from "../auth.jsx";
import { useCart } from "../cart.jsx";

// Checkout = shipping address + (mock) card payment.
//  - Country list comes from payment-service (GET /api/locations/countries).
//  - India: typing a 6-digit PIN code calls GET /api/locations/pincode/{pin} and fills
//    district and state, and offers the areas (post offices) of that PIN in a dropdown.
//    All 19,238 Indian PIN codes are covered (data (c) GeoNames, CC BY 4.0).
//    Picking an area sets its own district/state (some PINs span two districts).
//  - "Place order" sends everything to order-service (POST /api/orders), which charges the card
//    through payment-service. The card number is never stored; only brand + last 4 digits.

const brandOf = (n) => {
  if (/^4/.test(n)) return "Visa";
  if (/^3[47]/.test(n)) return "Amex";
  if (/^(5[1-5]|2[2-7])/.test(n)) return "Mastercard";
  if (/^(60|65|81|82|508)/.test(n)) return "RuPay";
  return "";
};
const formatCard = (v) => v.replace(/\D/g, "").slice(0, 19).replace(/(\d{4})(?=\d)/g, "$1 ");
const formatExpiry = (v) => {
  const d = v.replace(/\D/g, "").slice(0, 4);
  return d.length > 2 ? `${d.slice(0, 2)}/${d.slice(2)}` : d;
};

// Mock payment: any 12-19 digit number is approved, except these two (for testing failures)
const TEST_CARDS = [
  ["4111 1111 1111 1111", "approved"],
  ["4000 0000 0000 0002", "declined"],
  ["4000 0000 0000 9995", "insufficient funds"],
];

export default function Checkout() {
  const { user } = useAuth();
  const { cart, refresh } = useCart();
  const navigate = useNavigate();

  const [countries, setCountries] = useState([]);
  const [addr, setAddr] = useState({
    fullName: user?.name || "", phone: "", line1: "", line2: "",
    country: "IN", pincode: "", place: "", city: "", state: "",
  });
  const [areas, setAreas] = useState([]); // [{name, district, state}] for the current PIN
  const [pinMsg, setPinMsg] = useState("");
  const [card, setCard] = useState({ cardNumber: "", cardName: "", expiry: "", cvv: "" });
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    api("/api/locations/countries").then(setCountries).catch(() => setCountries([{ code: "IN", name: "India" }]));
  }, []);

  // PIN code lookup (India only), when exactly 6 digits are typed
  useEffect(() => {
    const pin = addr.pincode;
    if (addr.country !== "IN" || !/^\d{6}$/.test(pin)) return;
    setPinMsg("Looking up PIN code…");
    api(`/api/locations/pincode/${pin}?country=IN`)
      .then((r) => {
        setAreas(r.areas);
        const first = r.areas.find((x) => x.district === r.city) || r.areas[0];
        setAddr((a) => ({ ...a, city: first.district, state: first.state, place: first.name }));
        setPinMsg(`✓ ${r.city}, ${r.state}`);
      })
      .catch((e) => {
        setAreas([]);
        setPinMsg(`${e.message}. Check the PIN, or enter city and state yourself.`);
      });
  }, [addr.pincode, addr.country]);

  const set = (key) => (e) => {
    const value = e.target.value;
    // a new PIN or country makes the auto-filled city/state/place wrong: clear them
    const clear = (key === "country" || key === "pincode") && areas.length > 0;
    if (key === "country" || key === "pincode") {
      setAreas([]);
      setPinMsg("");
    }
    setAddr((a) => ({ ...a, [key]: value, ...(clear ? { city: "", state: "", place: "" } : {}) }));
  };

  const isIndia = addr.country === "IN";
  const digits = card.cardNumber.replace(/\D/g, "");
  const brand = brandOf(digits);

  const placeOrder = async (e) => {
    e.preventDefault();
    setError("");
    setSubmitting(true);
    try {
      const order = await api("/api/orders", { method: "POST", body: { address: addr, payment: { ...card, cardNumber: digits } } });
      await refresh(); // the cart was emptied by order-service
      navigate(`/orders?placed=${order.id}`);
    } catch (err) {
      setError(err.message);
    } finally {
      setSubmitting(false);
    }
  };

  if (cart.items.length === 0) {
    return <div className="panel narrow"><h1>Nothing to check out</h1><p><Link to="/">Continue shopping</Link></p></div>;
  }

  return (
    <form className="checkout" onSubmit={placeOrder}>
      <div>
        <section className="panel">
          <h2>1. Shipping address</h2>
          <div className="form-grid">
            <label className="span2">Full name<input required value={addr.fullName} onChange={set("fullName")} autoComplete="name" /></label>
            <label>Phone<input required value={addr.phone} onChange={set("phone")} inputMode="tel" autoComplete="tel" placeholder="98765 43210" /></label>
            <label>Country
              <select value={addr.country} onChange={set("country")} autoComplete="country">
                {countries.map((c) => <option key={c.code} value={c.code}>{c.name}</option>)}
              </select>
            </label>
            <label>{isIndia ? "PIN code" : "Postal code"}
              <input required value={addr.pincode} onChange={set("pincode")} autoComplete="postal-code"
                     inputMode={isIndia ? "numeric" : "text"} maxLength={isIndia ? 6 : 12}
                     placeholder={isIndia ? "e.g. 560001" : ""} />
              {pinMsg && <small className={pinMsg.startsWith("✓") ? "ok" : "muted"}>{pinMsg}</small>}
            </label>
            {areas.length > 0 ? (
              <label>Area / post office ({areas.length})
                <select
                  value={Math.max(0, areas.findIndex((x) => x.name === addr.place && x.district === addr.city))}
                  onChange={(e) => {
                    const x = areas[Number(e.target.value)];
                    setAddr((a) => ({ ...a, place: x.name, city: x.district, state: x.state }));
                  }}>
                  {areas.map((x, i) => (
                    <option key={i} value={i}>{x.name}{areas.some((y) => y.district !== x.district) ? ` (${x.district})` : ""}</option>
                  ))}
                </select>
              </label>
            ) : (
              <label>Area / place<input value={addr.place} onChange={set("place")} /></label>
            )}
            <label className="span2">Address line 1<input required value={addr.line1} onChange={set("line1")} placeholder="House / flat no., building, street" autoComplete="address-line1" /></label>
            <label className="span2">Address line 2 (optional)<input value={addr.line2} onChange={set("line2")} placeholder="Landmark" autoComplete="address-line2" /></label>
            <label>City / district<input required value={addr.city} onChange={set("city")} autoComplete="address-level2" /></label>
            <label>State<input required value={addr.state} onChange={set("state")} autoComplete="address-level1" /></label>
          </div>
          {isIndia && (
            <p className="hint">
              Every Indian PIN code is supported. PIN data ©{" "}
              <a href="https://www.geonames.org" target="_blank" rel="noreferrer">GeoNames</a> (CC BY 4.0).
            </p>
          )}
        </section>

        <section className="panel">
          <h2>2. Payment <span className="mock">MOCK, no real money</span></h2>
          <div className="form-grid">
            <label className="span2">Card number {brand && <span className="brand-tag">{brand}</span>}
              <input required value={card.cardNumber} inputMode="numeric" autoComplete="off" placeholder="1234 5678 9012 3456"
                     onChange={(e) => setCard({ ...card, cardNumber: formatCard(e.target.value) })} />
            </label>
            <label className="span2">Name on card<input required value={card.cardName} autoComplete="off" onChange={(e) => setCard({ ...card, cardName: e.target.value })} /></label>
            <label>Expiry (MM/YY)
              <input required value={card.expiry} inputMode="numeric" placeholder="12/28" autoComplete="off"
                     onChange={(e) => setCard({ ...card, expiry: formatExpiry(e.target.value) })} />
            </label>
            <label>CVV
              <input required type="password" value={card.cvv} inputMode="numeric" maxLength={4} autoComplete="off"
                     onChange={(e) => setCard({ ...card, cvv: e.target.value.replace(/\D/g, "") })} />
            </label>
          </div>
          <details className="hint">
            <summary>Test cards</summary>
            <ul>
              {TEST_CARDS.map(([n, r]) => (
                <li key={n}><button type="button" className="linkish" onClick={() => setCard({ ...card, cardNumber: n })}>{n}</button> → {r}</li>
              ))}
            </ul>
            Any 12–19 digit number works. Any future expiry, any 3-digit CVV.
          </details>
        </section>
      </div>

      <aside className="panel summary">
        <h2>Order summary</h2>
        <ul className="mini-lines">
          {cart.items.map((it) => (
            <li key={it.productId}><span>{it.image} {it.name} × {it.qty}</span><span>{rupees(it.price * it.qty)}</span></li>
          ))}
        </ul>
        <p className="row"><span>Delivery</span><span className="free">FREE</span></p>
        <p className="row total"><span>Total</span><span>{rupees(cart.total)}</span></p>
        {error && <p className="msg err" role="alert">{error}</p>}
        <button className="primary" type="submit" disabled={submitting}>
          {submitting ? "Processing payment…" : `Pay ${rupees(cart.total)}`}
        </button>
      </aside>
    </form>
  );
}
