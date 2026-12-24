import { createContext, useCallback, useContext, useEffect, useState } from "react";
import { api, getToken, setToken, setUnauthorizedHandler } from "./api.js";

// Who is logged in. The JWT is kept in localStorage (fine for a lab; real shops often use
// httpOnly cookies so page scripts can't read the token).
const AuthContext = createContext(null);
const USER_KEY = "minishop.user";

export function AuthProvider({ children }) {
  const [user, setUser] = useState(() => {
    try {
      return getToken() ? JSON.parse(localStorage.getItem(USER_KEY)) : null;
    } catch {
      return null;
    }
  });

  const save = (token, u) => {
    setToken(token);
    localStorage.setItem(USER_KEY, JSON.stringify(u));
    setUser(u);
  };

  const logout = useCallback(() => {
    setToken(null);
    localStorage.removeItem(USER_KEY);
    setUser(null);
  }, []);

  useEffect(() => setUnauthorizedHandler(logout), [logout]);

  const login = async (email, password) => {
    const res = await api("/api/auth/login", { method: "POST", body: { email, password } });
    save(res.token, res.user);
    return res.user;
  };

  const signup = async (name, email, password) => {
    const res = await api("/api/auth/signup", { method: "POST", body: { name, email, password } });
    save(res.token, res.user);
    return res.user;
  };

  return <AuthContext.Provider value={{ user, login, signup, logout }}>{children}</AuthContext.Provider>;
}

export const useAuth = () => useContext(AuthContext);
