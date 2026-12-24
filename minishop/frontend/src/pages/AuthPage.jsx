import { useState } from "react";
import { Link, useLocation, useNavigate } from "react-router-dom";
import { useAuth } from "../auth.jsx";

// Log in and sign up share one form. After success, go back to the page that asked for login.
export default function AuthPage({ mode }) {
  const isSignup = mode === "signup";
  const { login, signup } = useAuth();
  const navigate = useNavigate();
  const location = useLocation();
  const from = location.state?.from || "/";

  const [name, setName] = useState("");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  const submit = async (e) => {
    e.preventDefault();
    setError("");
    setBusy(true);
    try {
      if (isSignup) await signup(name, email, password);
      else await login(email, password);
      navigate(from, { replace: true });
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <form className="panel auth" onSubmit={submit}>
      <h1>{isSignup ? "Create your account" : "Log in"}</h1>
      {isSignup && (
        <label>Name<input required value={name} onChange={(e) => setName(e.target.value)} autoComplete="name" /></label>
      )}
      <label>Email<input required type="email" value={email} onChange={(e) => setEmail(e.target.value)} autoComplete="email" /></label>
      <label>Password
        <input required type="password" minLength={isSignup ? 8 : undefined} value={password}
               onChange={(e) => setPassword(e.target.value)} autoComplete={isSignup ? "new-password" : "current-password"} />
        {isSignup && <small className="muted">At least 8 characters</small>}
      </label>
      {error && <p className="msg err" role="alert">{error}</p>}
      <button className="primary" type="submit" disabled={busy}>{busy ? "Please wait…" : isSignup ? "Sign up" : "Log in"}</button>
      <p className="muted">
        {isSignup
          ? <>Already have an account? <Link to="/login" state={location.state}>Log in</Link></>
          : <>New to MiniShop? <Link to="/signup" state={location.state}>Create an account</Link></>}
      </p>
    </form>
  );
}
