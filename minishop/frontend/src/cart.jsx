import { createContext, useCallback, useContext, useEffect, useState } from "react";
import { api } from "./api.js";
import { useAuth } from "./auth.jsx";

// The cart lives in cart-service (Redis), per user. This context keeps a copy for the header count.
const CartContext = createContext(null);
const EMPTY = { items: [], count: 0, total: 0 };

export function CartProvider({ children }) {
  const { user } = useAuth();
  const [cart, setCart] = useState(EMPTY);

  const refresh = useCallback(async () => {
    if (!user) return setCart(EMPTY);
    try {
      setCart(await api("/api/cart"));
    } catch {
      setCart(EMPTY);
    }
  }, [user]);

  useEffect(() => {
    refresh();
  }, [refresh]);

  const add = async (product, qty = 1) => {
    const { id, name, price, image } = product;
    setCart(await api("/api/cart/items", { method: "POST", body: { productId: id, name, price, image, qty } }));
  };
  const setQty = async (productId, qty) =>
    setCart(await api(`/api/cart/items/${productId}`, { method: "PUT", body: { qty } }));
  const remove = async (productId) => setCart(await api(`/api/cart/items/${productId}`, { method: "DELETE" }));

  return <CartContext.Provider value={{ cart, add, setQty, remove, refresh }}>{children}</CartContext.Provider>;
}

export const useCart = () => useContext(CartContext);
