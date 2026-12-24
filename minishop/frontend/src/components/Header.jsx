import { useEffect, useState } from "react";
import { Link, useNavigate, useSearchParams } from "react-router-dom";
import { useAuth } from "../auth.jsx";
import { useCart } from "../cart.jsx";

export default function Header() {
  const { user, logout } = useAuth();
  const { cart } = useCart();
  const navigate = useNavigate();
  const [params] = useSearchParams();
  const [q, setQ] = useState(params.get("q") || "");

  // keep the box in sync when the URL changes (e.g. clicking a category clears the search)
  useEffect(() => setQ(params.get("q") || ""), [params]);

  const search = (e) => {
    e.preventDefault();
    const next = new URLSearchParams();
    if (q.trim()) next.set("q", q.trim());
    navigate(`/?${next}`);
  };

  return (
    <header className="top">
      <Link to="/" className="logo">MiniShop</Link>

      <form className="search" onSubmit={search} role="search">
        <input
          type="search"
          value={q}
          onChange={(e) => setQ(e.target.value)}
          placeholder="Search products, brands, categories…"
          aria-label="Search products"
        />
        <button type="submit">Search</button>
      </form>

      <nav className="nav">
        {user ? (
          <>
            <span className="hello">Hi, {user.name.split(" ")[0]}</span>
            <Link to="/orders">Orders</Link>
            <button className="linkish" onClick={() => { logout(); navigate("/"); }}>Log out</button>
          </>
        ) : (
          <>
            <Link to="/login">Log in</Link>
            <Link to="/signup" className="btn-small">Sign up</Link>
          </>
        )}
        <Link to="/cart" className="cart-link" aria-label={`Cart, ${cart.count} items`}>
          🛒 <span className="badge">{cart.count}</span>
        </Link>
      </nav>
    </header>
  );
}
