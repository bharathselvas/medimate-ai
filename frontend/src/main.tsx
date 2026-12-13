// Extraction candidates persist server-side, but medicines are saved only after review.
import React, { FormEvent, useEffect, useMemo, useState } from "react";
import { createRoot } from "react-dom/client";
import {
  BrowserRouter,
  Navigate,
  NavLink,
  Route,
  Routes,
  useNavigate,
} from "react-router-dom";
import {
  QueryClient,
  QueryClientProvider,
  useMutation,
  useQuery,
  useQueryClient,
  MutationCache,
} from "@tanstack/react-query";
import {
  Activity,
  AlertTriangle,
  Bell,
  BookOpen,
  Bot,
  CalendarClock,
  Check,
  ClipboardPlus,
  FileScan,
  HeartPulse,
  LayoutDashboard,
  LogOut,
  Menu,
  PackagePlus,
  Pill,
  Plus,
  Send,
  Settings,
  ShieldCheck,
  Smartphone,
  Trash2,
  UserRound,
  X,
} from "lucide-react";
import { Cell, Pie, PieChart, ResponsiveContainer, Tooltip } from "recharts";
import "./styles.css";

const API = import.meta.env.VITE_API_URL || (import.meta.env.DEV ? "http://localhost:8000" : "");
type Any = Record<string, any>;
const hasSession = () => localStorage.getItem("medimate_session") === "1";

function urlBase64ToUint8Array(base64String: string) {
  const padding = "=".repeat((4 - (base64String.length % 4)) % 4);
  const base64 = (base64String + padding).replace(/-/g, "+").replace(/_/g, "/");
  const raw = window.atob(base64);
  const output = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i += 1) output[i] = raw.charCodeAt(i);
  return output;
}
function detectDeviceLabel() {
  const ua = navigator.userAgent || "";
  if (/iPhone|iPod/i.test(ua)) return "iPhone / Apple Watch";
  if (/iPad/i.test(ua)) return "iPad";
  if (/Android/i.test(ua)) return "Android Phone / Watch";
  if (/Mac/i.test(ua)) return "Mac Browser";
  if (/Windows/i.test(ua)) return "Windows Browser";
  return "Web Browser";
}
function isIosBrowser() {
  return (
    /iPad|iPhone|iPod/.test(navigator.userAgent) ||
    (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1)
  );
}
function isStandalonePwa() {
  return (
    window.matchMedia("(display-mode: standalone)").matches ||
    (navigator as Any).standalone === true
  );
}
function syncAppBadge(count: number) {
  const nav = navigator as Any;
  if (typeof nav.setAppBadge === "function") {
    void (count > 0 ? nav.setAppBadge(count) : nav.clearAppBadge?.()).catch(() => undefined);
  }
}
const androidBridge = () => (typeof window !== "undefined" ? (window as Any).MediMateAndroid : undefined);
const isAndroidWebView = () => Boolean(androidBridge());
let deferredInstallPrompt: Any | null = null;
const installListeners = new Set<() => void>();
if (typeof window !== "undefined") {
  window.addEventListener("beforeinstallprompt", (e: Event) => {
    e.preventDefault();
    deferredInstallPrompt = e;
    installListeners.forEach((fn) => fn());
  });
  window.addEventListener("appinstalled", () => {
    deferredInstallPrompt = null;
    installListeners.forEach((fn) => fn());
  });
}
function useInstallPrompt() {
  const [ready, setReady] = useState(Boolean(deferredInstallPrompt));
  const [installed, setInstalled] = useState(isStandalonePwa());
  useEffect(() => {
    const sync = () => {
      setReady(Boolean(deferredInstallPrompt));
      setInstalled(isStandalonePwa());
    };
    installListeners.add(sync);
    sync();
    return () => {
      installListeners.delete(sync);
    };
  }, []);
  const install = async () => {
    if (!deferredInstallPrompt) return false;
    await deferredInstallPrompt.prompt();
    await deferredInstallPrompt.userChoice?.catch(() => undefined);
    deferredInstallPrompt = null;
    installListeners.forEach((fn) => fn());
    return true;
  };
  return { ready, installed, install };
}
async function api(path: string, options: RequestInit = {}) {
  const res = await fetch(API + path, {
    ...options,
    credentials: "include",
    headers: {
      ...(options.body instanceof FormData
        ? {}
        : { "Content-Type": "application/json" }),
      ...(options.headers || {}),
    },
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok)
    throw new Error(
      (Array.isArray(data.detail)
        ? data.detail.map((x: Any) => x.msg).join("; ")
        : data.detail) ||
        data.error?.message ||
        "Request failed",
    );
  return data;
}
const q = (key: string, path: string) =>
  useQuery({ queryKey: [key, path], queryFn: () => api(path), retry: 1,
    refetchInterval: ["dashboard", "doses"].includes(key) ? 30_000 : false });
function useToast() {
  const [message, setMessage] = useState("");
  const show = (m: string) => {
    setMessage(m);
    setTimeout(() => setMessage(""), 4000);
  };
  return { message, show };
}
function Loading() {
  return (
    <div className="loading">
      <span /> Loading your health workspace…
    </div>
  );
}
function ErrorBox({ error, retry }: { error: any; retry?: () => void }) {
  return (
    <div className="error">
      {error?.message || "Something went wrong"}{" "}
      {retry && <button onClick={retry}>Try again</button>}
    </div>
  );
}
const plural = (unit: string, n: number) =>
  n !== 1 && /^[a-z]{3,}$/.test(unit) && !unit.endsWith("s") ? unit + "s" : unit;
const todayIso = () => new Date().toLocaleDateString("en-CA");
const dayName = (iso: string, timezone?: string) =>
  new Date(/Z$|[+-]\d{2}:\d{2}$/.test(iso) ? iso : iso + "Z")
    .toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", ...(timezone ? { timeZone: timezone } : {}) });

const MEAL_TIMINGS = ["Before food", "After food", "With food", "Empty stomach", "At bedtime"] as const;
const DOSAGE_FORMS = ["Tablet", "Capsule", "Syrup", "Liquid", "Injection", "Cream", "Ointment", "Drops", "Inhaler", "Patch", "Other"] as const;
const DOSE_UNITS = ["tablet", "capsule", "mL", "mg", "g", "drop", "puff", "patch", "application"] as const;
const ROUTES = ["Oral", "Topical", "Inhaled", "Nasal", "Eye", "Ear", "Injection", "Other"] as const;
const FREQUENCIES = ["Once daily", "Twice daily", "Three times daily", "Daily", "Weekly", "Selected weekdays", "As needed", "One time"] as const;

function FieldLabel({
  htmlFor,
  text,
  required,
}: {
  htmlFor: string;
  text: string;
  required?: boolean;
}) {
  return (
    <div className="field-head">
      <label htmlFor={htmlFor}>{text}</label>
      {required && (
        <span className="req" aria-hidden="true" title="Required">
          *
        </span>
      )}
    </div>
  );
}

function Auth() {
  const nav = useNavigate();
  const { show, message } = useToast();
  const installPrompt = useInstallPrompt();
  const [mode, setMode] = useState<"login" | "register">("login");
  const [form, setForm] = useState({ email: "", password: "", full_name: "" });
  const login = useMutation<Any, Error, boolean>({
    mutationFn: (demo) =>
      api(demo ? "/api/auth/demo" : `/api/auth/${mode}`, {
        method: "POST",
        body: JSON.stringify(form),
      }),
    onSuccess: (data) => {
      client.clear();
      localStorage.setItem("medimate_session", "1");
      if (isAndroidWebView()) {
        androidBridge()?.syncAuth?.(data?.token || "", API || window.location.origin);
      }
      nav("/");
    },
    onError: (e) => show(e.message),
  });
  return (
    <main className="auth">
      <section className="auth-brand">
        <div className="brand-mark">
          <HeartPulse />
        </div>
        <p className="eyebrow">MEDICATION MANAGEMENT, MADE CLEAR</p>
        <h1>Care, organised.</h1>
        <p>
          MediMate AI brings your medicines, schedules, and health documents
          into one private workspace.
        </p>
        <ul>
          <li>
            <Check /> Keep an accurate daily record
          </li>
          <li>
            <Check /> Review prescriptions before adding medicines
          </li>
          <li>
            <Check /> Ask informed, safety-conscious questions
          </li>
        </ul>
      </section>
      <section className="auth-card">
        <div className="brand small">
          <HeartPulse /> MediMate <span>AI</span>
        </div>
        <h2>
          {mode === "login" ? "Welcome back" : "Create your private workspace"}
        </h2>
        <p className="muted">
          {mode === "login"
            ? "Sign in to manage your medication plan."
            : "Your records stay separated from every other account."}
        </p>
        <form
          onSubmit={(e) => {
            e.preventDefault();
            login.mutate(false);
          }}
        >
          <label>
            Email
            <input
              type="email"
              required
              value={form.email}
              onChange={(e) => setForm({ ...form, email: e.target.value })}
            />
          </label>
          {mode === "register" && (
            <label>
              Full name
              <input
                required
                value={form.full_name}
                onChange={(e) =>
                  setForm({ ...form, full_name: e.target.value })
                }
              />
            </label>
          )}
          <label>
            Password
            <input
              type="password"
              minLength={8}
              required
              value={form.password}
              onChange={(e) => setForm({ ...form, password: e.target.value })}
            />
          </label>
          <button className="primary wide" disabled={login.isPending}>
            {login.isPending
              ? "Please wait…"
              : mode === "login"
                ? "Sign in"
                : "Create account"}
          </button>
        </form>
        {message && <ErrorBox error={{ message }} />}
        <button
          className="link"
          onClick={() => setMode(mode === "login" ? "register" : "login")}
        >
          {mode === "login"
            ? "Need an account? Create one"
            : "Already have an account? Sign in"}
        </button>
        <div className="or">or</div>
        <button
          className="demo"
          onClick={() => login.mutate(true)}
          disabled={login.isPending}
        >
          Try the demo account <span>→</span>
        </button>
        {!installPrompt.installed && installPrompt.ready && (
          <div className="app-install-strip">
            <p>
              <b>Install MediMate</b> on your phone for reminders with its own icon:
            </p>
            <div className="notif-row">
              <button type="button" className="secondary" onClick={() => void installPrompt.install()}>
                <Smartphone size={15} /> Install Web App
              </button>
            </div>
          </div>
        )}
        <p className="fine">
          MediMate AI does not replace your clinician or pharmacist.
        </p>
      </section>
    </main>
  );
}

const navItems = [
  ["/", "Dashboard", LayoutDashboard],
  ["/medications", "Medicines", Pill],
  ["/stock", "Stock", PackagePlus],
  ["/scan", "Prescription scan", FileScan],
  ["/assistant", "AI assistant", Bot],
  ["/safety", "Safety centre", ShieldCheck],
  ["/knowledge", "Knowledge base", BookOpen],
  ["/profile", "Profile", UserRound],
  ["/settings", "Settings", Settings],
] as const;
function Shell() {
  const nav = useNavigate();
  const [open, setOpen] = useState(false);
  const me = q("me", "/api/auth/me");
  const dashSnap = useQuery({
    queryKey: ["dashboard", "/api/dashboard"],
    queryFn: () => api("/api/dashboard"),
    enabled: Boolean(me.data),
    refetchInterval: 30_000,
  });
  const prefsSnap = useQuery({
    queryKey: ["notif-prefs", "/api/notifications/preferences"],
    queryFn: () => api("/api/notifications/preferences"),
    enabled: Boolean(me.data),
  });
  useEffect(() => {
    if ("serviceWorker" in navigator && !isAndroidWebView()) {
      navigator.serviceWorker.register("/sw.js").catch(() => undefined);
    }
    const refreshFromNative = () => {
      void client.invalidateQueries();
    };
    window.addEventListener("medimate-dose-updated", refreshFromNative);
    let channel: BroadcastChannel | null = null;
    if (typeof BroadcastChannel !== "undefined") {
      channel = new BroadcastChannel("medimate-notifications");
      channel.onmessage = refreshFromNative;
    }
    return () => {
      window.removeEventListener("medimate-dose-updated", refreshFromNative);
      channel?.close();
    };
  }, []);
  useEffect(() => {
    if (!me.data || !isAndroidWebView()) return;
    void api("/api/auth/mobile-session", { method: "POST" })
      .then((res) => {
        androidBridge()?.syncAuth?.(res?.token || "", API || window.location.origin);
      })
      .catch(() => undefined);
  }, [me.data?.id]);
  useEffect(() => {
    if (!me.data || !dashSnap.data?.events || !prefsSnap.data) return;
    if (isAndroidWebView()) {
      androidBridge()?.syncSnapshot?.(
        JSON.stringify(prefsSnap.data),
        JSON.stringify(dashSnap.data.events),
      );
      return;
    }
    const prefs = prefsSnap.data;
    if (!prefs.enabled || !prefs.due_reminders || typeof Notification === "undefined" || Notification.permission !== "granted") {
      return;
    }
    const inQuietHours = (ms: number, tz?: string) => {
      if (!prefs.quiet_hours_enabled || !prefs.quiet_start || !prefs.quiet_end || prefs.quiet_start === prefs.quiet_end) return false;
      const hm = new Date(ms).toLocaleTimeString("en-GB", {
        hour: "2-digit",
        minute: "2-digit",
        hour12: false,
        ...(tz ? { timeZone: tz } : {}),
      });
      return prefs.quiet_start < prefs.quiet_end
        ? hm >= prefs.quiet_start && hm < prefs.quiet_end
        : hm >= prefs.quiet_start || hm < prefs.quiet_end;
    };
    const leadMs = Number(prefs.lead_minutes || 0) * 60_000;
    const now = Date.now();
    const timers: number[] = [];
    for (const ev of dashSnap.data.events) {
      if (ev.status !== "upcoming" || ev.recorded_at) continue;
      const iso = /Z$|[+-]\d{2}:\d{2}$/.test(ev.scheduled_at) ? ev.scheduled_at : `${ev.scheduled_at}Z`;
      const dueMs = new Date(iso).getTime() - leadMs;
      const delay = dueMs - now;
      if (Number.isNaN(delay) || delay < -1500 || delay > 6 * 3600_000) continue;
      if (inQuietHours(Math.max(dueMs, now), ev.profile_timezone)) continue;
      const key = `medimate_exact_${ev.id}_${prefs.lead_minutes || 0}`;
      if (localStorage.getItem(key)) continue;
      const med = ev.medication || {};
      const title = prefs.lead_minutes > 0
        ? `In ${prefs.lead_minutes}m: ${med.name || "Medicine"} ${med.strength || ""}`.trim()
        : `Due now: ${med.name || "Medicine"} ${med.strength || ""}`.trim();
      const body = `Take ${med.dose_quantity ?? 1} ${med.dose_unit || "dose"} at ${dayName(ev.scheduled_at, ev.profile_timezone)}${med.meal_timing ? ` · ${med.meal_timing}` : ""}`;
      const id = window.setTimeout(() => {
        if (localStorage.getItem(key)) return;
        localStorage.setItem(key, "1");
        const opts: NotificationOptions = {
          body,
          icon: "/icon-192.png",
          badge: "/badge-72.png",
          tag: `dose-${ev.id}`,
          requireInteraction: true,
        };
        if ("serviceWorker" in navigator) {
          void navigator.serviceWorker.ready
            .then((reg) => reg.showNotification(title, opts))
            .catch(() => {
              try { new Notification(title, opts); } catch {}
            });
        } else {
          try { new Notification(title, opts); } catch {}
        }
      }, Math.max(0, delay));
      timers.push(id);
    }
    return () => {
      timers.forEach((id) => window.clearTimeout(id));
    };
  }, [me.data, dashSnap.data, prefsSnap.data]);
  if (me.isLoading) return <Loading />;
  if (me.isError) {
    localStorage.removeItem("medimate_session");
    return <Navigate to="/login" />;
  }
  return (
    <div className="shell">
      {open && <div className="aside-backdrop" onClick={() => setOpen(false)} aria-hidden="true" />}
      <aside className={open ? "open" : ""}>
        <div className="brand">
          <HeartPulse /> MediMate <span>AI</span>
          <button className="close" onClick={() => setOpen(false)}>
            <X />
          </button>
        </div>
        <nav>
          {navItems.map(([to, label, Icon]) => (
            <NavLink
              end={to === "/"}
              key={to}
              to={to}
              onClick={() => setOpen(false)}
            >
              <Icon size={19} />
              {label}
            </NavLink>
          ))}
        </nav>
        <div className="side-bottom">
          <div className="avatar">{me.data.full_name?.[0] || "U"}</div>
          <div>
            <b>{me.data.full_name || "Member"}</b>
            <small>
              {me.data.is_demo ? "Demo account" : "Private account"}
            </small>
          </div>
          <button
            title="Sign out"
            onClick={async () => {
              await api("/api/auth/logout", { method: "POST" });
              androidBridge()?.clearAuth?.();
              client.clear();
              localStorage.removeItem("medimate_session");
              nav("/login");
            }}
          >
            <LogOut size={18} />
          </button>
        </div>
      </aside>
      <div className="mobilebar">
        <div className="mobilebar-left">
          <button aria-label="Open menu" onClick={() => setOpen(true)}>
            <Menu />
          </button>
          <div className="brand small">
            <HeartPulse /> MediMate <span>AI</span>
          </div>
        </div>
        <NavLink className="mobilebar-alerts" to="/settings" aria-label="Alert settings">
          <Bell size={19} />
        </NavLink>
      </div>
      <main className="content">
        <Routes>
          <Route path="/" element={<Dashboard />} />
          <Route path="/medications" element={<Medications />} />
          <Route path="/schedule" element={<Navigate to="/" replace />} />
          <Route path="/stock" element={<Stock />} />
          <Route path="/scan" element={<Scanner />} />
          <Route path="/assistant" element={<Assistant />} />
          <Route path="/safety" element={<Safety />} />
          <Route path="/knowledge" element={<Knowledge />} />
          <Route path="/profile" element={<Profile />} />
          <Route path="/settings" element={<SettingsPage />} />
        </Routes>
      </main>
      <div className="mobile-tabs">
        <NavLink end to="/">
          <LayoutDashboard size={20} />
          <span>Home</span>
        </NavLink>
        <NavLink to="/medications">
          <Pill size={20} />
          <span>Meds</span>
        </NavLink>
        <NavLink to="/scan">
          <FileScan size={20} />
          <span>Scan</span>
        </NavLink>
        <NavLink to="/assistant">
          <Bot size={20} />
          <span>AI Chat</span>
        </NavLink>
        <NavLink to="/settings">
          <Bell size={20} />
          <span>Alerts</span>
        </NavLink>
      </div>
    </div>
  );
}
function PageHead({
  title,
  children,
  description,
}: {
  title: string;
  description: string;
  children?: React.ReactNode;
}) {
  return (
    <header className="page-head">
      <div>
        <p className="eyebrow">MEDIMATE AI</p>
        <h1>{title}</h1>
        <p>{description}</p>
      </div>
      {children}
    </header>
  );
}
function greeting() {
  const h = new Date().getHours();
  return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening";
}
function Dashboard() {
  const qc = useQueryClient();
  const d = q("dashboard", "/api/dashboard");
  const me = q("me", "/api/auth/me");
  const firstName = (me.data?.full_name || "").trim().split(/\s+/)[0];
  const setStatus = useMutation({
    mutationFn: ({ id, status }: { id: number; status: string }) =>
      api(`/api/doses/${id}/status`, {
        method: "POST",
        body: JSON.stringify({ status }),
      }),
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ["dashboard"] });
      void qc.invalidateQueries({ queryKey: ["doses"] });
      void qc.invalidateQueries({ predicate: (item) => String(item.queryKey[0]).startsWith("stock") });
    },
  });
  useEffect(() => {
    if (d.data) syncAppBadge((d.data.overdue || 0) + (d.data.missed || 0));
  }, [d.data]);
  if (d.isLoading) return <Loading />;
  if (d.isError) return <ErrorBox error={d.error} retry={d.refetch} />;
  const x = d.data;
  const total = x.events.length;
  const chart = [
    { name: "Taken", value: x.taken, color: "#0f8b8d" },
    { name: "Pending", value: x.pending, color: "#dcecf0" },
    { name: "Needs attention", value: x.needs_attention, color: "#f2b84b" },
  ];
  return (
    <>
      <PageHead
        title={`${greeting()}${firstName ? ", " + firstName : ""}`}
        description="Your daily overview, Today’s schedule, dose confirmation, and saved schedules in one place."
      >
        <div className="quick">
          <NavLink to="/medications">
            <Plus /> Add medicine
          </NavLink>
          <NavLink className="quick-soft" to="/scan">
            <FileScan /> Scan prescription
          </NavLink>
          <NavLink className="quick-soft" to="/settings">
            <Bell /> Alert settings
          </NavLink>
        </div>
      </PageHead>
      {x.is_demo && (
        <div className="demo-banner">
          <AlertTriangle size={18} />
          <span>
            <b>Demo account:</b> the health records shown here are sample data.
          </span>
        </div>
      )}
      <section className="stats">
        <Stat
          title="Active medicines"
          value={x.active_medicines}
          icon={<Pill />}
        />
        <Stat
          title="Taken today"
          value={`${x.taken}/${total || 0}`}
          icon={<Check />}
        />
        <Stat
          title="Pending doses"
          value={x.pending}
          icon={<CalendarClock />}
        />
        <Stat
          title="Needs attention"
          value={x.needs_attention}
          alert
          icon={<AlertTriangle />}
        />
      </section>
      <section className="card timeline">
        <div className="card-title">
          <h2>Today’s schedule</h2>
          <span className="muted">
            {total ? `${x.taken} of ${total} confirmed · Taken doses update stock` : "Daily plan"}
          </span>
        </div>
        {x.events.length ? (
          x.events.map((e: Any) => (
            <DoseRow
              key={e.id}
              event={e}
              onAction={(id, status) => setStatus.mutate({ id, status })}
            />
          ))
        ) : (
          <Empty text="No doses are scheduled for today. Add a schedule to see upcoming doses here." />
        )}
        {setStatus.isError && <ErrorBox error={setStatus.error} />}
      </section>
      <section className="grid-two lower">
        <article className="card progress">
          <div>
            <h2>Today’s progress</h2>
            <p className="muted">
              Doses you have confirmed today.
            </p>
          </div>
          <div className="donut">
            <ResponsiveContainer width="100%" height={170}>
              <PieChart>
                <Pie
                  data={chart}
                  dataKey="value"
                  innerRadius={52}
                  outerRadius={72}
                  paddingAngle={3}
                  isAnimationActive={false}
                >
                  {chart.map((a) => (
                    <Cell key={a.name} fill={a.color} />
                  ))}
                </Pie>
                <Tooltip />
              </PieChart>
            </ResponsiveContainer>
            <strong>
              {x.taken} <small>taken</small>
            </strong>
          </div>
        </article>
        <article className="card">
          <div className="card-title">
            <h2>Stock attention</h2>
            <NavLink to="/stock">Manage stock</NavLink>
          </div>
          {x.low_stock.length || x.stock_unknown?.length ? (
            [...x.low_stock, ...(x.stock_unknown || [])].map((s: Any) => (
              <div className="stockline" key={s.medication.id}>
                <div className="pill-icon">
                  <Pill />
                </div>
                <div>
                  <b>{s.medication.name}</b>
                  <p>
                    {s.reason || `${s.balance} ${s.medication.dose_unit} remaining · threshold ${s.medication.low_stock_threshold}`}
                  </p>
                </div>
                <span className="badge warn">{s.reason ? "Review" : "Low"}</span>
              </div>
            ))
          ) : (
            <Empty text="No tracked medicine is low on stock." />
          )}
        </article>
      </section>
      <ScheduleBuilder />
      <ScheduleManager />
      <article className="card safety-callout lower">
        <ShieldCheck />
        <div>
          <h2>Safety centre</h2>
          <p>
            Check your medicines against your allergies and look for
            duplicates.
          </p>
          <NavLink to="/safety">Open safety centre →</NavLink>
        </div>
      </article>
    </>
  );
}
function Stat({
  title,
  value,
  icon,
  alert,
}: {
  title: string;
  value: any;
  icon: React.ReactNode;
  alert?: boolean;
}) {
  return (
    <article className={"stat " + (alert ? "alert" : "")}>
      <div>{icon}</div>
      <span>{title}</span>
      <strong>{value}</strong>
    </article>
  );
}
function DoseRow({
  event,
  onAction,
}: {
  event: Any;
  onAction?: (id: number, status: string) => void;
}) {
  const display = event.display_status || event.status;
  const label =
    ({ upcoming: "Due", overdue: "Overdue", missed: event.recorded_at ? "Missed" : "Not confirmed", taken: "Taken", skipped: "Skipped" } as Record<string, string>)[display] || display;
  return (
    <div className="dose-row">
      <div className="time">{dayName(event.scheduled_at, event.profile_timezone)}</div>
      <div className="dose-info">
        <b>{event.medication?.name}</b>
        <span>
          {event.medication?.strength} · {event.medication?.dose_quantity}{" "}
          {event.medication?.dose_unit}
          {event.medication?.meal_timing && <span className="meal-tag">{event.medication.meal_timing}</span>}
        </span>
      </div>
      <span
        className={
          "badge " +
          (display === "taken" ? "good" : display === "upcoming" ? "" : "warn")
        }
      >
        {label}
      </span>
      {onAction && (
        <div className="dose-buttons">
          {([["taken", "Taken"], ["skipped", "Skip"], ["missed", "Missed"]] as const).map(([status, text]) => {
            const current = event.recorded_at && event.status === status;
            return (
              <button
                key={status}
                className={current ? "selected" : ""}
                disabled={current}
                aria-pressed={!!current}
                onClick={() => onAction(event.id, status)}
              >
                {current && <Check size={14} />} {text}
              </button>
            );
          })}
        </div>
      )}
    </div>
  );
}
function Empty({ text }: { text: string }) {
  return <p className="empty">{text}</p>;
}

const blankMed = () => ({
  name: "",
  generic_name: "",
  strength: "",
  dosage_form: "Tablet",
  route: "Oral",
  dose_quantity: 1 as number | string,
  dose_unit: "tablet",
  frequency: "",
  meal_timing: "",
  instructions: "",
  start_date: todayIso(),
  end_date: "",
  status: "active",
  prescriber: "",
  low_stock_threshold: "" as number | string,
});
function Medications() {
  const qc = useQueryClient(),
    [status, setStatus] = useState(""),
    [search, setSearch] = useState(""),
    [editing, setEditing] = useState<Any | null>(null);
  const meds = q(
    "medications",
    `/api/medications?${new URLSearchParams(status ? { status } : {}).toString()}`,
  );
  const schedules = q("schedules", "/api/schedules");
  const schedulesByMed = useMemo(() => {
    const map = new Map<number, Any[]>();
    for (const s of schedules.data || []) {
      const list = map.get(s.medication_id) || [];
      list.push(s);
      map.set(s.medication_id, list);
    }
    return map;
  }, [schedules.data]);
  const setMedicationStatus = useMutation({
    mutationFn: ({ medicine, next }: { medicine: Any; next: string }) =>
      api(`/api/medications/${medicine.id}`, {
        method: "PUT",
        body: JSON.stringify({ ...medicine, status: next }),
      }),
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ["medications"] });
      void qc.invalidateQueries({ queryKey: ["dashboard"] });
      void qc.invalidateQueries({ queryKey: ["doses"] });
      void qc.invalidateQueries({ queryKey: ["schedules"] });
      void qc.invalidateQueries({ queryKey: ["safety"] });
    },
  });
  const list = (meds.data || []).filter((m: Any) =>
    m.name.toLowerCase().includes(search.toLowerCase()),
  );
  return (
    <>
      <PageHead
        title="Medicines"
        description="All your medicines in one place. Add, edit, pause or stop a medicine."
      >
        <button className="primary" onClick={() => setEditing(blankMed())}>
          <Plus /> Add medicine
        </button>
      </PageHead>
      <div className="toolbar">
        <input
          placeholder="Search medicines"
          value={search}
          onChange={(e) => setSearch(e.target.value)}
        />
        <select value={status} onChange={(e) => setStatus(e.target.value)}>
          <option value="">All statuses</option>
          <option>active</option>
          <option>paused</option>
          <option>completed</option>
          <option>discontinued</option>
        </select>
      </div>
      {meds.isLoading ? (
        <Loading />
      ) : meds.isError ? (
        <ErrorBox error={meds.error} retry={meds.refetch} />
      ) : (
        <div className="med-grid">
          {list.map((m: Any) => (
            <article className="med-card" key={m.id}>
              <div className="card-title">
                <div className="pill-icon">
                  <Pill />
                </div>
                <span
                  className={"badge " + (m.status === "active" ? "good" : "")}
                >
                  {m.status}
                </span>
              </div>
              <h2>{m.name}</h2>
              <p>{m.generic_name || "Generic name not recorded"}</p>
              <div className="medicine-spec">
                <span>{m.strength}</span>
                <span>{m.dosage_form}</span>
                <span>{m.route}</span>
              </div>
              <p className="instruction">
                {m.dose_quantity} {m.dose_unit} ·{" "}
                {m.frequency || "No frequency entered"}
                {m.meal_timing && <span className="meal-tag">{m.meal_timing}</span>}
              </p>
              <p className="med-times-line">
                <CalendarClock size={13} />{" "}
                {(schedulesByMed.get(m.id) || []).filter((s: Any) => s.active).length
                  ? (schedulesByMed.get(m.id) || [])
                      .filter((s: Any) => s.active)
                      .map((s: Any) => s.local_time)
                      .join(" · ")
                  : "No dose times scheduled"}
              </p>
              <div className="card-actions">
                <button onClick={() => setEditing(m)}>Edit</button>
                  {m.status !== "active" && (
                    <button disabled={setMedicationStatus.isPending} onClick={() => setMedicationStatus.mutate({ medicine: m, next: "active" })}>Reactivate</button>
                  )}
                  {m.status !== "paused" && m.status !== "completed" && m.status !== "discontinued" && (
                    <button disabled={setMedicationStatus.isPending} onClick={() => setMedicationStatus.mutate({ medicine: m, next: "paused" })}>Pause</button>
                  )}
                  {m.status !== "completed" && (
                    <button disabled={setMedicationStatus.isPending} onClick={() => setMedicationStatus.mutate({ medicine: m, next: "completed" })}>Complete</button>
                  )}
                  {m.status !== "discontinued" && (
                    <button className="danger-link" disabled={setMedicationStatus.isPending} onClick={() => setMedicationStatus.mutate({ medicine: m, next: "discontinued" })}>Discontinue</button>
                  )}
              </div>
            </article>
          ))}
          {!list.length && (
            <Empty text="No medicines match this view. Add a medicine to get started." />
          )}
        </div>
      )}
      {editing && (
        <MedicationModal
          value={editing}
          existingSchedules={editing.id ? schedulesByMed.get(editing.id) || [] : []}
          close={() => setEditing(null)}
          saved={() => {
            setEditing(null);
            void qc.invalidateQueries({ queryKey: ["medications"] });
            void qc.invalidateQueries({ queryKey: ["dashboard"] });
            void qc.invalidateQueries({ queryKey: ["doses"] });
            void qc.invalidateQueries({ queryKey: ["schedules"] });
            void qc.invalidateQueries({ queryKey: ["safety"] });
          }}
        />
      )}
    </>
  );
}
type MedScheduleDraft = {
  id?: number;
  local_time: string;
  recurrence: string;
  weekdays: number[];
  start_date: string;
  end_date: string;
  active: boolean;
  removed?: boolean;
  origSignature?: string;
};
const scheduleSig = (s: {
  local_time: string;
  recurrence: string;
  weekdays: number[];
  start_date: string;
  end_date: string;
  active: boolean;
}) =>
  JSON.stringify([
    s.local_time,
    s.recurrence,
    [...s.weekdays].sort((a, b) => a - b),
    s.start_date,
    s.end_date,
    s.active,
  ]);
const toScheduleDraft = (s: Any): MedScheduleDraft => {
  const weekdays = String(s.weekday_values || "")
    .split(",")
    .filter(Boolean)
    .map(Number);
  const draft: MedScheduleDraft = {
    id: s.id,
    local_time: s.local_time || "08:00",
    recurrence: s.recurrence || "daily",
    weekdays,
    start_date: s.start_date || todayIso(),
    end_date: s.end_date || "",
    active: Boolean(s.active),
  };
  return { ...draft, origSignature: scheduleSig(draft) };
};
function MedicationModal({
  value,
  existingSchedules,
  close,
  saved,
}: {
  value: Any;
  existingSchedules: Any[];
  close: () => void;
  saved: () => void;
}) {
  const [form, setForm] = useState<Any>({
    ...value,
    meal_timing: value.meal_timing || "",
    low_stock_threshold: value.low_stock_threshold ?? "",
  });
  const [scheduleRows, setScheduleRows] = useState<MedScheduleDraft[]>(() =>
    existingSchedules.filter((s) => s.active).map(toScheduleDraft),
  );
  const [schedulesTouched, setSchedulesTouched] = useState(false);
  useEffect(() => {
    if (schedulesTouched) return;
    setScheduleRows(existingSchedules.filter((s) => s.active).map(toScheduleDraft));
  }, [existingSchedules, schedulesTouched]);
  const { show, message } = useToast();
  const mutation = useMutation({
    mutationFn: async () => {
      const activeDrafts = scheduleRows.filter((r) => !r.removed);
      for (const r of activeDrafts) {
        if (!r.local_time) throw new Error("Enter a time for every scheduled dose");
        if (r.recurrence === "weekdays" && !r.weekdays.length) {
          throw new Error("Choose at least one weekday for Selected weekdays schedules");
        }
      }
      const savedMed = await api(form.id ? `/api/medications/${form.id}` : "/api/medications", {
        method: form.id ? "PUT" : "POST",
        body: JSON.stringify({
          ...form,
          dose_quantity: Number(form.dose_quantity),
          end_date: form.end_date || null,
          low_stock_threshold:
            form.low_stock_threshold === "" || form.low_stock_threshold === null
              ? null
              : Number(form.low_stock_threshold),
        }),
      });
      const medId = savedMed?.id || form.id;
      const ops: Promise<unknown>[] = [];
      for (const row of scheduleRows) {
        if (row.removed) {
          if (row.id) ops.push(api(`/api/schedules/${row.id}`, { method: "DELETE" }));
          continue;
        }
        const payload = {
          medication_id: Number(medId),
          recurrence: row.recurrence,
          local_time: row.local_time,
          start_date: row.start_date || form.start_date || todayIso(),
          end_date: (row.end_date || form.end_date) || null,
          weekdays: row.recurrence === "weekdays" ? row.weekdays : [],
          active: row.active,
        };
        if (row.id) {
          const nextSig = scheduleSig({
            local_time: payload.local_time,
            recurrence: payload.recurrence,
            weekdays: payload.weekdays,
            start_date: payload.start_date,
            end_date: row.end_date || "",
            active: payload.active,
          });
          if (nextSig !== row.origSignature) {
            ops.push(
              api(`/api/schedules/${row.id}`, {
                method: "PUT",
                body: JSON.stringify(payload),
              }),
            );
          }
        } else {
          ops.push(
            api("/api/schedules", {
              method: "POST",
              body: JSON.stringify(payload),
            }),
          );
        }
      }
      if (ops.length) await Promise.all(ops);
      return savedMed;
    },
    onSuccess: saved,
    onError: (e: any) => show(e.message),
  });
  const addScheduleTime = (time = "08:00") => {
    setSchedulesTouched(true);
    setScheduleRows((prev) => [
      ...prev,
      {
        local_time: time,
        recurrence: "daily",
        weekdays: [],
        start_date: form.start_date || todayIso(),
        end_date: form.end_date || "",
        active: true,
      },
    ]);
  };
  const updateRow = (idx: number, patch: Partial<MedScheduleDraft>) => {
    setSchedulesTouched(true);
    setScheduleRows((prev) =>
      prev.map((row, i) => (i === idx ? { ...row, ...patch } : row)),
    );
  };
  const removeRow = (idx: number) => {
    setSchedulesTouched(true);
    setScheduleRows((prev) =>
      prev
        .map((row, i) => (i === idx ? (row.id ? { ...row, removed: true } : null) : row))
        .filter(Boolean) as MedScheduleDraft[],
    );
  };
  const input = (key: string, label: string, type = "text", req = false) => {
    const id = `med-${key}`;
    return (
      <div className="field">
        <FieldLabel htmlFor={id} text={label} required={req} />
        <input
          id={id}
          type={type}
          required={req}
          min={key === "dose_quantity" ? "0.001" : key === "low_stock_threshold" ? "0" : undefined}
          step={type === "number" ? "any" : undefined}
          value={form[key] ?? ""}
          onChange={(e) => setForm({ ...form, [key]: e.target.value })}
        />
      </div>
    );
  };
  const formOptions = DOSAGE_FORMS.includes(form.dosage_form) ? [...DOSAGE_FORMS] : [form.dosage_form, ...DOSAGE_FORMS];
  const routeOptions = ROUTES.includes(form.route) ? [...ROUTES] : [form.route, ...ROUTES];
  const mealOptions = !form.meal_timing || MEAL_TIMINGS.includes(form.meal_timing) ? [...MEAL_TIMINGS] : [form.meal_timing, ...MEAL_TIMINGS];
  return (
    <div className="modal-back">
      <section className="modal">
        <div className="card-title">
          <h2>{form.id ? "Edit medicine" : "Add medicine"}</h2>
          <button type="button" onClick={close}>
            <X />
          </button>
        </div>
        <p className="muted">
          Historical records are retained. Fields marked <span className="req">*</span> are required.
        </p>
        <form
          className="form-grid"
          onSubmit={(e) => {
            e.preventDefault();
            mutation.mutate();
          }}
        >
          {input("name", "Medicine name", "text", true)}
          {input("generic_name", "Generic name")}
          {input("strength", "Strength", "text", true)}
          {input("dose_quantity", "Dose quantity", "number", true)}
          <div className="field">
            <FieldLabel htmlFor="med-dosage-form" text="Dosage form" />
            <select
              id="med-dosage-form"
              value={form.dosage_form}
              onChange={(e) => setForm({ ...form, dosage_form: e.target.value })}
            >
              {formOptions.map((opt) => <option key={opt} value={opt}>{opt}</option>)}
            </select>
          </div>
          {input("dose_unit", "Dose unit", "text", true)}
          <div className="field">
            <FieldLabel htmlFor="med-route" text="Route" />
            <select
              id="med-route"
              value={form.route}
              onChange={(e) => setForm({ ...form, route: e.target.value })}
            >
              {routeOptions.map((opt) => <option key={opt} value={opt}>{opt}</option>)}
            </select>
          </div>
          {input("frequency", "Frequency")}
          <div className="field">
            <FieldLabel htmlFor="med-meal-timing" text="When to take (food timing)" />
            <select
              id="med-meal-timing"
              value={form.meal_timing}
              onChange={(e) => setForm({ ...form, meal_timing: e.target.value })}
            >
              <option value="">Anytime / not specified</option>
              {mealOptions.map((opt) => <option key={opt} value={opt}>{opt}</option>)}
            </select>
          </div>
          {input("start_date", "Start date", "date", true)}
          {input("end_date", "End date", "date")}
          <div className="field">
            <FieldLabel htmlFor="med-status" text="Status" />
            <select
              id="med-status"
              value={form.status}
              onChange={(e) => setForm({ ...form, status: e.target.value })}
            >
              <option>active</option>
              <option>paused</option>
              <option>completed</option>
              <option>discontinued</option>
            </select>
          </div>
          {input("low_stock_threshold", "Low-stock threshold", "number")}
          <div className="field full med-times-box">
            <div className="med-times-head">
              <div>
                <b>Scheduled dose times</b>
                <p className="fine">
                  View, edit, add, or remove reminder times for this medicine.
                </p>
              </div>
              <button
                type="button"
                className="secondary"
                onClick={() => {
                  const used = new Set(scheduleRows.filter((r) => !r.removed).map((r) => r.local_time));
                  const next = ["08:00", "14:00", "20:00", "22:00"].find((t) => !used.has(t)) || "09:00";
                  addScheduleTime(next);
                }}
              >
                <Plus size={14} /> Add time
              </button>
            </div>
            {scheduleRows.some((r) => !r.removed) ? (
              <div className="med-times-list">
                {scheduleRows.map((row, idx) =>
                  row.removed ? null : (
                    <div className="med-time-item" key={row.id ? `s-${row.id}` : `new-${idx}`}>
                      <div className="med-time-controls">
                        <label>
                          Dose time
                          <input
                            type="time"
                            aria-label={`Schedule time ${idx + 1}`}
                            required
                            value={row.local_time}
                            onChange={(e) => updateRow(idx, { local_time: e.target.value })}
                          />
                        </label>
                        <label>
                          Repeat
                          <select
                            aria-label={`Schedule repeat ${idx + 1}`}
                            value={row.recurrence}
                            onChange={(e) => updateRow(idx, { recurrence: e.target.value })}
                          >
                            <option value="daily">Every day</option>
                            <option value="weekdays">Selected weekdays</option>
                            <option value="one_time">One time</option>
                          </select>
                        </label>
                        <button
                          type="button"
                          className="med-time-del"
                          aria-label={`Remove time ${row.local_time}`}
                          title="Remove dose time"
                          onClick={() => removeRow(idx)}
                        >
                          <Trash2 size={15} />
                        </button>
                      </div>
                      {row.recurrence === "weekdays" && (
                        <fieldset className="weekdays">
                          {WEEKDAYS.map((dayLabel, dayIdx) => (
                            <button
                              type="button"
                              key={dayLabel}
                              className={row.weekdays.includes(dayIdx) ? "selected" : ""}
                              onClick={() =>
                                updateRow(idx, {
                                  weekdays: row.weekdays.includes(dayIdx)
                                    ? row.weekdays.filter((d) => d !== dayIdx)
                                    : [...row.weekdays, dayIdx],
                                })
                              }
                            >
                              {dayLabel}
                            </button>
                          ))}
                        </fieldset>
                      )}
                    </div>
                  ),
                )}
              </div>
            ) : (
              <p className="fine">
                No dose times scheduled yet. Tap <b>Add time</b> above to set daily reminders.
              </p>
            )}
          </div>
          <div className="field full">
            <FieldLabel htmlFor="med-instructions" text="Instructions" />
            <textarea
              id="med-instructions"
              value={form.instructions}
              onChange={(e) => setForm({ ...form, instructions: e.target.value })}
            />
          </div>
          <div className="field full">
            <FieldLabel htmlFor="med-prescriber" text="Prescribing information" />
            <input
              id="med-prescriber"
              value={form.prescriber}
              onChange={(e) => setForm({ ...form, prescriber: e.target.value })}
            />
          </div>
          {message && (
            <div className="full">
              <ErrorBox error={{ message }} />
            </div>
          )}
          <div className="modal-actions full">
            <button type="button" onClick={close}>
              Cancel
            </button>
            <button className="primary" disabled={mutation.isPending}>
              {mutation.isPending ? "Saving…" : "Save medicine"}
            </button>
          </div>
        </form>
      </section>
    </div>
  );
}

function ScheduleBuilder() {
  const qc = useQueryClient();
  const meds = q("medications", "/api/medications?status=active");
  const [f, setF] = useState({
    medication_id: "",
    recurrence: "daily",
    local_time: "08:00",
    start_date: todayIso(),
    end_date: "",
    weekdays: [] as number[],
  });
  const [show, setShow] = useState(false);
  const m = useMutation({
    mutationFn: () =>
      api("/api/schedules", {
        method: "POST",
        body: JSON.stringify({
          ...f,
          medication_id: Number(f.medication_id),
          end_date: f.end_date || null,
        }),
      }),
    onSuccess: () => {
      setShow(false);
      setF((x) => ({ ...x, medication_id: "", weekdays: [] }));
      void qc.invalidateQueries({ queryKey: ["schedules"] });
      void qc.invalidateQueries({ queryKey: ["doses"] });
      void qc.invalidateQueries({ queryKey: ["dashboard"] });
    },
  });
  return (
    <section className="inline-action">
      <div>
        <h2>Add a dose time</h2>
        <p>Choose when to take a medicine and it will appear in your daily list.</p>
      </div>
      <button className="primary" onClick={() => setShow(true)}>
        <Plus /> Create schedule
      </button>
      {show && (
        <div className="modal-back">
          <section className="modal smallmodal">
            <div className="card-title">
              <h2>New schedule</h2>
              <button onClick={() => setShow(false)}>
                <X />
              </button>
            </div>
            <form
              className="form-grid"
              onSubmit={(e) => {
                e.preventDefault();
                m.mutate();
              }}
            >
              <div className="field full">
                <FieldLabel htmlFor="sched-med" text="Medicine" required />
                <select
                  id="sched-med"
                  required
                  value={f.medication_id}
                  onChange={(e) =>
                    setF({ ...f, medication_id: e.target.value })
                  }
                >
                  <option value="">Select a medicine</option>
                  {(meds.data || []).map((x: Any) => (
                    <option value={x.id} key={x.id}>
                      {x.name}
                    </option>
                  ))}
                </select>
              </div>
              <div className="field">
                <FieldLabel htmlFor="sched-repeat" text="Repeat" required />
                <select
                  id="sched-repeat"
                  value={f.recurrence}
                  onChange={(e) => setF({ ...f, recurrence: e.target.value })}
                >
                  <option value="daily">Every day</option>
                  <option value="weekdays">Selected weekdays</option>
                  <option value="one_time">One time</option>
                </select>
              </div>
              <div className="field">
                <FieldLabel htmlFor="sched-time" text="Scheduled time" required />
                <input
                  id="sched-time"
                  required
                  type="time"
                  value={f.local_time}
                  onChange={(e) => setF({ ...f, local_time: e.target.value })}
                />
              </div>
              {f.recurrence === "weekdays" && (
                <fieldset className="full weekdays">
                  <legend>Weekdays</legend>
                  {["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"].map(
                    (v, i) => (
                      <button
                        type="button"
                        className={f.weekdays.includes(i) ? "selected" : ""}
                        onClick={() =>
                          setF({
                            ...f,
                            weekdays: f.weekdays.includes(i)
                              ? f.weekdays.filter((x) => x !== i)
                              : [...f.weekdays, i],
                          })
                        }
                        key={v}
                      >
                        {v}
                      </button>
                    ),
                  )}
                </fieldset>
              )}
              <div className="field">
                <FieldLabel htmlFor="sched-start" text="Start date" required />
                <input
                  id="sched-start"
                  required
                  type="date"
                  value={f.start_date}
                  onChange={(e) => setF({ ...f, start_date: e.target.value })}
                />
              </div>
              <label>
                End date (optional)
                <input
                  type="date"
                  value={f.end_date}
                  onChange={(e) => setF({ ...f, end_date: e.target.value })}
                />
              </label>
              {meds.data && !meds.data.length && (
                <div className="full">
                  <p className="fine">
                    You have no active medicines yet.{" "}
                    <NavLink to="/medications">Add a medicine first →</NavLink>
                  </p>
                </div>
              )}
              {m.isError && (
                <div className="full">
                  <ErrorBox error={m.error} />
                </div>
              )}
              <div className="modal-actions full">
                <button type="button" onClick={() => setShow(false)}>
                  Cancel
                </button>
                <button className="primary">Create schedule</button>
              </div>
            </form>
          </section>
        </div>
      )}
    </section>
  );
}

const WEEKDAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
function ScheduleManager() {
  const qc = useQueryClient();
  const data = q("schedules", "/api/schedules");
  const meds = q("medications", "/api/medications");
  const [editing, setEditing] = useState<Any | null>(null);
  const mutation = useMutation({
    mutationFn: (x: Any) =>
      api("/api/schedules/" + x.id, {
        method: "PUT",
        body: JSON.stringify({
          ...x,
          end_date: x.end_date || null,
          weekdays: (x.weekday_values || "")
            .split(",")
            .filter(Boolean)
            .map(Number),
        }),
      }),
    onSuccess: () => {
      setEditing(null);
      void qc.invalidateQueries({ queryKey: ["schedules"] });
      void qc.invalidateQueries({ queryKey: ["doses"] });
      void qc.invalidateQueries({ queryKey: ["dashboard"] });
    },
  });
  return (
    <section className="card schedule-list">
      <div className="card-title">
        <h2>Saved schedules</h2>
      </div>
      {data.isError && <ErrorBox error={data.error} />}
      {data.data && !data.data.length && (
        <Empty text="No schedules yet. Use “Create schedule” above to add a dose time." />
      )}
      {(data.data || []).map((x: Any) => {
        const med = meds.data?.find((m: Any) => m.id === x.medication_id);
        const days = (x.weekday_values || "").split(",").filter(Boolean).map((d: string) => WEEKDAYS[Number(d)]).join(", ");
        const repeat = x.recurrence === "daily" ? "Every day" : x.recurrence === "one_time" ? `Once on ${x.start_date}` : days;
        const state = !x.active ? ["Stopped", ""] : med?.status === "active" ? ["Active", "good"] : ["Medicine paused", "warn"];
        return (
          <div className="schedule-row" key={x.id}>
            <div className="time">{x.local_time}</div>
            <div className="dose-info">
              <b>{med?.name || "Medicine"}</b>
              <span>{repeat}{x.end_date ? ` · until ${x.end_date}` : ""}</span>
            </div>
            <span className={"badge " + state[1]}>{state[0]}</span>
            <div className="row-actions">
              <button onClick={() => setEditing({ ...x })}>Edit</button>
              <button
                className={x.active ? "danger-link" : ""}
                disabled={mutation.isPending}
                onClick={() => mutation.mutate({ ...x, active: !x.active })}
              >
                {x.active ? "Stop" : "Resume"}
              </button>
            </div>
          </div>
        );
      })}
      {mutation.isError && <ErrorBox error={mutation.error} />}{" "}
      {editing && (
        <form
          className="form-grid"
          onSubmit={(e) => {
            e.preventDefault();
            mutation.mutate(editing);
          }}
        >
          <label>
            Time
            <input
              required
              type="time"
              value={editing.local_time}
              onChange={(e) =>
                setEditing({ ...editing, local_time: e.target.value })
              }
            />
          </label>
          <label>
            Start
            <input
              required
              type="date"
              value={editing.start_date}
              onChange={(e) =>
                setEditing({ ...editing, start_date: e.target.value })
              }
            />
          </label>
          <label>
            End
            <input
              type="date"
              value={editing.end_date || ""}
              onChange={(e) =>
                setEditing({ ...editing, end_date: e.target.value })
              }
            />
          </label>
          <label>
            Repeat
            <select
              value={editing.recurrence}
              onChange={(e) =>
                setEditing({ ...editing, recurrence: e.target.value })
              }
            >
              <option value="daily">Daily</option>
              <option value="weekdays">Weekdays</option>
              <option value="one_time">Once</option>
            </select>
          </label>
          {editing.recurrence === "weekdays" && (
            <fieldset className="full weekdays">
              <legend>Weekdays</legend>
              {WEEKDAYS.map((v, i) => {
                const current = (editing.weekday_values || "").split(",").filter(Boolean).map(Number);
                const on = current.includes(i);
                return (
                  <button
                    type="button"
                    key={v}
                    className={on ? "selected" : ""}
                    onClick={() =>
                      setEditing({
                        ...editing,
                        weekday_values: (on ? current.filter((d: number) => d !== i) : [...current, i]).sort().join(","),
                      })
                    }
                  >
                    {v}
                  </button>
                );
              })}
            </fieldset>
          )}
          <div className="modal-actions full">
            <button type="button" onClick={() => setEditing(null)}>
              Cancel
            </button>
            <button className="primary" disabled={mutation.isPending}>Save schedule</button>
          </div>
        </form>
      )}
    </section>
  );
}

function Stock() {
  const meds = q("medications", "/api/medications?status=active");
  const [selected, setSelected] = useState<Any | null>(null);
  return (
    <>
      <PageHead
        title="Medicine stock"
        description="See how much of each medicine you have left. Stock goes down automatically when you mark a dose as taken."
      />
      {meds.isLoading ? (
        <Loading />
      ) : meds.isError ? (
        <ErrorBox error={meds.error} retry={meds.refetch} />
      ) : (
        <div className="stock-grid">
          {meds.data.map((m: Any) => (
            <StockCard key={m.id} medicine={m} onOpen={() => setSelected(m)} />
          ))}
        </div>
      )}
      {selected && (
        <StockModal medicine={selected} close={() => setSelected(null)} />
      )}
    </>
  );
}
function StockCard({
  medicine,
  onOpen,
}: {
  medicine: Any;
  onOpen: () => void;
}) {
  const data = q(
    "stock" + medicine.id,
    `/api/medications/${medicine.id}/stock`,
  );
  if (data.isLoading)
    return (
      <article className="card">
        <Loading />
      </article>
    );
  const balance = data.data?.balance;
  const low =
    data.data?.known && !data.data?.inconsistent &&
    medicine.low_stock_threshold !== null &&
    medicine.low_stock_threshold !== undefined &&
    balance !== null && balance <= medicine.low_stock_threshold;
  return (
    <article className="card stock-card">
      <div className="card-title">
        <div className="pill-icon">
          <Pill />
        </div>
        {low && <span className="badge warn">Low stock</span>}
      </div>
      <h2>{medicine.name}</h2>
      <strong className={"stock-number" + (data.data?.known && !data.data?.inconsistent ? "" : " muted-number")}>
        {data.data?.inconsistent ? "Check units" : !data.data?.known ? "Not set" : <>{balance} <small>{plural(medicine.dose_unit, balance)} left</small></>}
      </strong>
      {data.data?.negative && <p className="error" role="alert">More doses were recorded than stock added. Update the count to fix this.</p>}
      {data.data?.inconsistent && <p className="error" role="alert">Some stock entries use a different unit from this medicine. Open stock history to review.</p>}
      {!data.data?.known && !data.data?.inconsistent && <p className="fine">Add how many you have and MediMate will count down as you take doses.</p>}
      <p className="fine">
        Low-stock alert at: {medicine.low_stock_threshold ?? "not set"}
      </p>
      <button className="text-action" onClick={onOpen}>{data.data?.known ? "Update stock →" : "Add stock →"}</button>
    </article>
  );
}
function StockModal({ medicine, close }: { medicine: Any; close: () => void }) {
  const qc = useQueryClient();
  const data = q(
    "stockmodal" + medicine.id,
    `/api/medications/${medicine.id}/stock`,
  );
  const [form, setForm] = useState({
    quantity: "1" as string | number,
    transaction_type: "addition",
    unit: medicine.dose_unit,
    note: "",
  });
  const m = useMutation({
    mutationFn: () =>
      api(`/api/medications/${medicine.id}/stock`, {
        method: "POST",
        body: JSON.stringify({ ...form, quantity: Number(form.quantity) }),
      }),
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: ["stock" + medicine.id] });
      void qc.invalidateQueries({ queryKey: ["stockmodal" + medicine.id] });
      void qc.invalidateQueries({ queryKey: ["dashboard"] });
      setForm({ ...form, quantity: "1", note: "" });
    },
  });
  return (
    <div className="modal-back">
      <section className="modal">
        <div className="card-title">
          <h2>{medicine.name} stock</h2>
          <button type="button" onClick={close}>
            <X />
          </button>
        </div>
        <p className="muted">
          Current balance:{" "}
          <b>
            {data.data?.balance ?? "…"} {medicine.dose_unit}
          </b>
          . Adjustments are additive ledger entries, never overwritten history.
        </p>
        <form
          className="form-grid"
          onSubmit={(e) => {
            e.preventDefault();
            m.mutate();
          }}
        >
          <label>
            Quantity
            <input
              type="number"
              required
              min={form.transaction_type === "inventory_count" ? "0" : undefined}
              step="any"
              value={form.quantity}
              onChange={(e) =>
                setForm({ ...form, quantity: e.target.value })
              }
            />
          </label>
          <label>
            Transaction
            <select
              value={form.transaction_type}
              onChange={(e) =>
                setForm({ ...form, transaction_type: e.target.value })
              }
            >
              <option value="addition">Add stock</option>
              <option value="adjustment">Adjustment</option>
              <option value="inventory_count">Set counted balance</option>
            </select>
          </label>
          <label>
            Unit
            <input value={medicine.dose_unit} readOnly aria-describedby="stock-unit-note" />
          </label>
          <p id="stock-unit-note" className="fine full">Stock entries use the medicine’s dose unit. A mismatch is rejected.</p>
          <label className="full">
            Note
            <input
              value={form.note}
              onChange={(e) => setForm({ ...form, note: e.target.value })}
            />
          </label>
          <div className="modal-actions full">
            <button type="button" onClick={close}>
              Close
            </button>
            <button className="primary" disabled={m.isPending}>
              {m.isPending ? "Adding…" : "Add ledger entry"}
            </button>
          </div>
        </form>
        {m.isError && <ErrorBox error={m.error} />}
        <h3>Transaction history</h3>
        {data.data?.transactions.map((x: Any) => (
          <div className="ledger" key={x.id}>
            <span>{new Date(x.created_at).toLocaleDateString()}</span>
            <b
              className={
                x.transaction_type === "dose_deduction" ? "negative" : ""
              }
            >
              {x.transaction_type === "dose_deduction" ? "-" : "+"}
              {x.quantity}
            </b>
            <span>{x.transaction_type.replaceAll("_", " ")} · {x.unit || "unit not recorded"} {x.note && "· " + x.note}</span>
          </div>
        ))}
      </section>
    </div>
  );
}

const blankPrescriptionItem = () => ({
  name: "",
  generic_name: "",
  strength: "",
  dosage_form: "",
  route: "",
  dose_quantity: "",
  dose_unit: "",
  frequency: "",
  meal_timing: "",
  instructions: "",
  start_date: "",
  end_date: null,
  status: "active",
  prescriber: "",
  low_stock_threshold: null,
  confidence: "",
  uncertainty: "",
  schedule_times_text: "",
  recurrence: "",
  weekdays: [],
  duplicate_action: "",
});
const FORM_ALIASES: Record<string, string> = {
  tab: "Tablet",
  tabs: "Tablet",
  tablet: "Tablet",
  tablets: "Tablet",
  cap: "Capsule",
  caps: "Capsule",
  capsule: "Capsule",
  capsules: "Capsule",
  syp: "Syrup",
  syrup: "Syrup",
  liq: "Liquid",
  liquid: "Liquid",
  inj: "Injection",
  injection: "Injection",
  crm: "Cream",
  cream: "Cream",
  oint: "Ointment",
  ointment: "Ointment",
  drp: "Drops",
  drop: "Drops",
  drops: "Drops",
  inh: "Inhaler",
  inhaler: "Inhaler",
  patch: "Patch",
};
const UNIT_ALIASES: Record<string, string> = {
  tab: "tablet",
  tabs: "tablet",
  tablet: "tablet",
  tablets: "tablet",
  cap: "capsule",
  caps: "capsule",
  capsule: "capsule",
  capsules: "capsule",
  ml: "mL",
  mg: "mg",
  g: "g",
  drop: "drop",
  drops: "drop",
  puff: "puff",
  puffs: "puff",
  patch: "patch",
  patches: "patch",
  application: "application",
};
const FREQ_ALIASES: Record<string, string> = {
  od: "Once daily",
  "once daily": "Once daily",
  "once a day": "Once daily",
  "1 time daily": "Once daily",
  bd: "Twice daily",
  bid: "Twice daily",
  "twice daily": "Twice daily",
  "two times daily": "Twice daily",
  tds: "Three times daily",
  tid: "Three times daily",
  "three times daily": "Three times daily",
  daily: "Daily",
  weekly: "Weekly",
  sos: "As needed",
  "as needed": "As needed",
  "one time": "One time",
};
function normalizeScannedChoice(value: string, aliases: Record<string, string>, allowed: readonly string[]) {
  const cleaned = String(value || "").replace(/\.+$/, "").trim();
  if (!cleaned) return "";
  const exact = allowed.find((opt) => opt.toLowerCase() === cleaned.toLowerCase());
  if (exact) return exact;
  return aliases[cleaned.toLowerCase()] || String(value || "").trim();
}
function inferMealTiming(item: Any): { meal_timing: string; instructions: string } {
  const existing = String(item.meal_timing || "").trim();
  if (existing) {
    const match = MEAL_TIMINGS.find((m) => m.toLowerCase() === existing.toLowerCase());
    if (match) return { meal_timing: match, instructions: String(item.instructions || "").trim() };
  }
  const combined = `${item.instructions || ""} ${item.timing || ""} ${item.source_text || ""}`.toLowerCase();
  const patterns: [RegExp, string][] = [
    [/\b(before food|before meals?|pre[- ]?meal|before eating)\b/i, "Before food"],
    [/\b(after food|after meals?|post[- ]?meal|after eating)\b/i, "After food"],
    [/\b(with food|with meals?)\b/i, "With food"],
    [/\b(empty stomach)\b/i, "Empty stomach"],
    [/\b(at bedtime|before sleep|bedtime)\b/i, "At bedtime"],
  ];
  for (const [rx, label] of patterns) {
    if (rx.test(combined)) {
      const cleanedInstructions = String(item.instructions || "").replace(rx, "").replace(/^[\s,;·-]+|[\s,;·-]+$/g, "").trim();
      return { meal_timing: label, instructions: cleanedInstructions };
    }
  }
  return { meal_timing: existing, instructions: String(item.instructions || "").trim() };
}
const reviewCandidate = (item: Any) => {
  const dosage_form = normalizeScannedChoice(item.dosage_form || "", FORM_ALIASES, DOSAGE_FORMS);
  let dose_unit = normalizeScannedChoice(item.dose_unit || "", UNIT_ALIASES, DOSE_UNITS);
  if (!dose_unit) {
    if (dosage_form === "Tablet") dose_unit = "tablet";
    else if (dosage_form === "Capsule") dose_unit = "capsule";
    else if (dosage_form === "Syrup" || dosage_form === "Liquid") dose_unit = "mL";
  }
  const frequency = normalizeScannedChoice(item.frequency || "", FREQ_ALIASES, FREQUENCIES);
  const { meal_timing, instructions } = inferMealTiming(item);
  return {
    ...blankPrescriptionItem(),
    ...item,
    dosage_form,
    dose_unit,
    frequency,
    meal_timing,
    instructions,
    schedule_times_text: (item.timing || "").match(/\b(?:[01]\d|2[0-3]):[0-5]\d\b/g)?.join(", ") || "",
  };
};
const reviewedChoice = (item: Any, key: string) =>
  item[key] === "__other" ? String(item[`${key}_other`] || "").trim() : String(item[key] || "").trim();
function Scanner() {
  const qc = useQueryClient(),
    [file, setFile] = useState<File | null>(null),
    [upload, setUpload] = useState<Any | null>(null),
    [review, setReview] = useState<Any | null>(null),
    [selectedHistory, setSelectedHistory] = useState<Any | null>(null),
    [justConfirmed, setJustConfirmed] = useState(false);
  const history = q("prescriptions", "/api/prescriptions");
  const medicines = q("medications", "/api/medications");
  const { show, message } = useToast();
  const previewUrl = useMemo(() => (file ? URL.createObjectURL(file) : ""), [file]);
  useEffect(() => {
    return () => {
      if (previewUrl) URL.revokeObjectURL(previewUrl);
    };
  }, [previewUrl]);
  const openHistory = async (id: number) => {
    try {
      const result = await api(`/api/prescriptions/${id}`);
      setSelectedHistory(result);
      if (result.review_required) {
        setUpload(result.prescription);
        setReview({ ...result, items: result.items.map(reviewCandidate) });
      } else {
        setUpload(null);
        setReview(null);
      }
    } catch (error: any) { show(error.message); }
  };
  const removeHistory = async (id: number, imageOnly: boolean) => {
    try {
      await api(`/api/prescriptions/${id}${imageOnly ? "/image" : ""}`, { method: "DELETE" });
      void qc.invalidateQueries({ queryKey: ["prescriptions"] });
      if (selectedHistory?.prescription.id === id) setSelectedHistory(null);
      if (upload?.id === id && !imageOnly) { setUpload(null); setReview(null); }
      show(imageOnly ? "Source image removed; medicine history retained." : "Unconfirmed prescription removed.");
    } catch (error: any) { show(error.message); }
  };
  const m = useMutation({
    mutationFn: async () => {
      if (!file)
        throw new Error("Choose a JPG or PNG prescription image first");
      const body = new FormData();
      body.append("file", file);
      return api("/api/prescriptions/upload", { method: "POST", body });
    },
    onSuccess: (r) => {
      setUpload(r);
      setReview(null);
      setJustConfirmed(false);
    },
    onError: (e: any) => show(e.message),
  });
  const extract = useMutation({
    mutationFn: () => {
      if (!upload) throw new Error("Upload a prescription before extraction");
      return api(`/api/prescriptions/${upload.id}/extract`, { method: "POST" });
    },
    onSuccess: (r: any) =>
      setReview({
        ...r,
        items: (r.items || []).map(reviewCandidate),
      }),
    onError: (e: any) => show(e.message),
  });
  const confirm = useMutation({
    mutationFn: () => {
      if (!upload || !review) throw new Error("Review a prescription first");
      for (const item of review.items) {
        if (item.schedule_times_text?.trim() && !item.recurrence)
          throw new Error(`Choose Repeat for ${item.name || "this medicine"}, or clear the schedule times.`);
      }
      return api(`/api/prescriptions/${upload.id}/confirm`, {
        method: "POST",
        body: JSON.stringify(
          review.items.map(({ confidence, uncertainty, schedule_times_text, duplicate_action, ...item }: Any) => {
            const times = schedule_times_text.trim() ? schedule_times_text.split(",").map((value: string) => value.trim()).filter(Boolean) : [];
            return {
              ...item,
              dose_quantity: Number(item.dose_quantity),
              dosage_form: reviewedChoice(item, "dosage_form") || "Tablet",
              dose_unit: reviewedChoice(item, "dose_unit"),
              route: reviewedChoice(item, "route") || "Oral",
              frequency: reviewedChoice(item, "frequency"),
              meal_timing: item.meal_timing || "",
              end_date: item.end_date || null,
              schedule_times: times,
              recurrence: times.length ? item.recurrence : null,
              duplicate_action: duplicate_action || null,
            };
          }),
        ),
      });
    },
    onSuccess: (created: any) => {
      show(
        `${created.length} medicine${created.length === 1 ? "" : "s"} added after your review.`,
      );
      setReview(null);
      setUpload(null);
      setFile(null);
      setJustConfirmed(true);
      void qc.invalidateQueries({ queryKey: ["medications"] });
      void qc.invalidateQueries({ queryKey: ["dashboard"] });
      void qc.invalidateQueries({ queryKey: ["doses"] });
      void qc.invalidateQueries({ queryKey: ["schedules"] });
      void qc.invalidateQueries({ queryKey: ["safety"] });
      void qc.invalidateQueries({ queryKey: ["prescriptions"] });
    },
    onError: (e: any) => show(e.message),
  });
  const update = (index: number, key: string, value: any) =>
    setReview({
      ...review,
      items: (review?.items || []).map((x: Any, i: number) =>
        i === index ? { ...x, [key]: value } : x,
      ),
    });
  const itemMissing = (x: Any) => {
    const missing: string[] = [];
    if (!x.name.trim()) missing.push("Medicine name");
    if (!x.strength.trim()) missing.push("Strength");
    if (!(Number(x.dose_quantity) > 0)) missing.push("Amount per dose");
    const unit = reviewedChoice(x, "dose_unit");
    if (!unit || /^\d+(?:\.\d+)?$/.test(unit)) missing.push("Dose unit");
    if (!x.start_date) missing.push("Start date");
    if (/^(?:daily|once daily|twice daily|three times daily|weekly)$/.test(reviewedChoice(x, "dosage_form").toLowerCase())) missing.push("Medicine form");
    const times = x.schedule_times_text.trim() ? x.schedule_times_text.split(",").map((t: string) => t.trim()) : [];
    if (times.length && (!x.recurrence || times.some((t: string) => !/^([01]\d|2[0-3]):[0-5]\d$/.test(t)))) missing.push("Valid dose time(s) & pattern");
    if (x.recurrence && !times.length) missing.push("At least one dose time");
    if (x.recurrence === "weekdays" && !(x.weekdays || []).length) missing.push("Weekdays");
    if ((medicines.data || []).some((med: Any) => med.name.toLowerCase() === x.name.toLowerCase() && med.strength === x.strength) && !x.duplicate_action) missing.push("Duplicate action");
    return missing;
  };
  const missingSummary = (review?.items || []).flatMap((x: Any, i: number) => {
    const miss = itemMissing(x);
    return miss.length ? [`Medicine ${i + 1}: ${miss.join(", ")}`] : [];
  });
  const valid = Boolean(review?.items?.length) && missingSummary.length === 0;
  const field = (
    item: Any,
    index: number,
    key: string,
    label: string,
    type = "text",
    req = false,
    placeholder = "",
  ) => {
    const id = `rx-${index}-${key}`;
    return (
      <div className="field">
        <FieldLabel htmlFor={id} text={label} required={req} />
        <input
          id={id}
          type={type}
          required={req}
          placeholder={placeholder}
          min={key === "dose_quantity" ? "0.001" : undefined}
          step={key === "dose_quantity" ? "any" : undefined}
          value={item[key] ?? ""}
          onChange={(e) => update(index, key, e.target.value)}
        />
      </div>
    );
  };
  const choiceField = (item: Any, index: number, key: string, label: string, options: readonly string[], req = false) => {
    const current = String(item[key] || "");
    const id = `rx-${index}-${key}`;
    return (
      <div className="field">
        <FieldLabel htmlFor={id} text={label} required={req} />
        <select id={id} value={current} onChange={(e) => update(index, key, e.target.value)}>
          <option value="">Not specified</option>
          {options.map((option) => <option key={option} value={option}>{option}</option>)}
          {current && current !== "__other" && !options.includes(current) && <option value={current}>As scanned: {current}</option>}
          <option value="__other">Other (type below)</option>
        </select>
        {current === "__other" && <input aria-label={`${label} other value`} value={item[`${key}_other`] || ""} onChange={(e) => update(index, `${key}_other`, e.target.value)} placeholder="Enter exactly as written" />}
      </div>
    );
  };
  const scheduleTimes = (item: Any) => item.schedule_times_text ? String(item.schedule_times_text).split(",").map((val) => val.trim()) : [];
  const setScheduleTime = (item: Any, index: number, timeIndex: number, value: string) => {
    const times = scheduleTimes(item);
    times[timeIndex] = value;
    update(index, "schedule_times_text", times.join(", "));
  };
  const addPresetTime = (item: Any, index: number, clock: string) => {
    const times = scheduleTimes(item).filter(Boolean);
    if (!times.includes(clock) && times.length < 8) {
      update(index, "schedule_times_text", [...times, clock].join(", "));
    }
  };
  return (
    <>
      <PageHead
        title="Prescription scanner"
        description="Take a photo of a prescription. AI reads the medicines, you check them, and they are added to your list."
      />
      <section className="scan-layout">
        <article className="card scan-card">
          <div className="scan-icon">
            <FileScan />
          </div>
          <h2>Upload prescription image</h2>
          <p>
            A clear photo works best. JPG or PNG, up to 8 MB.
          </p>
          <input
            id="file"
            type="file"
            accept="image/jpeg,image/png"
            onChange={(e) => {
              setFile(e.target.files?.[0] || null);
              setUpload(null);
              setReview(null);
              setJustConfirmed(false);
            }}
          />
          <label className="file-label" htmlFor="file">
            {file ? file.name : "Choose image"}
          </label>
          {previewUrl && (
            <img
              className="preview"
              src={previewUrl}
              alt="Prescription preview"
            />
          )}
          <button
            className="primary wide"
            disabled={!file || m.isPending}
            onClick={() => m.mutate()}
          >
            {m.isPending ? "Uploading…" : "Securely upload"}
          </button>
          {message && <ErrorBox error={{ message }} />}
        </article>
        <article className="card workflow">
          <h2>How it works</h2>
          <ol>
            <li>Upload a photo of your prescription.</li>
            <li>AI reads the medicine details it can see clearly.</li>
            <li>Check and correct the details, and choose dose times.</li>
            <li>Confirm, and the medicines are added to your list and schedule.</li>
          </ol>
          <p className="notice">
            <ShieldCheck /> Nothing is saved until you confirm, so you stay in control.
          </p>
          {upload && (
            <div className="success">
              <Check /> Uploaded securely as <b>{upload.filename}</b>
              <button
                onClick={() => extract.mutate()}
                disabled={extract.isPending}
              >
                {extract.isPending
                  ? "Reading prescription…"
                  : "Extract with Gemini"}
              </button>
              {extract.isPending && (
                <p className="fine extract-wait">
                  <span className="dots"><i /><i /><i /></span> AI is reading your prescription. This usually takes 15–30 seconds.
                </p>
              )}
              <button onClick={() => setReview({ items: [blankPrescriptionItem()], warnings: ["Enter only details you have checked against the image."], review_required: true })}>Enter details manually</button>
            </div>
          )}
          {justConfirmed && <NavLink to="/">View Today's Medicines</NavLink>}
        </article>
      </section>
      <section className="card">
        <h2>Prescription history</h2>
        {history.isError && <ErrorBox error={history.error} retry={history.refetch} />}
        {!history.isLoading && !history.data?.length && <Empty text="No prescriptions uploaded yet." />}
        {(history.data || []).map((entry: Any) => (
          <div className="record" key={entry.id}>
            <span>{entry.filename} · {entry.status.replaceAll("_", " ")}</span>
            <button onClick={() => openHistory(entry.id)}>Open</button>
            {entry.status !== "confirmed" && <button className="danger-link" onClick={() => removeHistory(entry.id, false)}>Delete</button>}
            {entry.status === "confirmed" && entry.has_image && <button className="danger-link" onClick={() => removeHistory(entry.id, true)}>Remove image</button>}
          </div>
        ))}
        {selectedHistory && selectedHistory.prescription.status === "confirmed" && (
          <div>
            <h3>Confirmed medicines</h3>
            {selectedHistory.items.map((item: Any, index: number) => <p key={index}>
              <b>{item.name} · {item.strength}</b><br />
              Dose: {item.dose_quantity} {item.dose_unit}; frequency: {item.frequency || "unknown"}; times: {item.schedule_times?.join(", ") || "schedule needed"}; duration: {item.duration || "unknown"}.<br />
              {item.instructions && <>Instructions: {item.instructions}</>}
            </p>)}
          </div>
        )}
      </section>
      {review && (
        <section className="card prescription-review">
          <div className="card-title">
            <div>
              <h2>Review extracted medicines</h2>
              <p className="muted">
                Fields marked <span className="req">*</span> are required before confirming.
              </p>
            </div>
            <button
              className="primary"
              onClick={() =>
                setReview({
                  ...review,
                  items: [...review.items, blankPrescriptionItem()],
                })
              }
            >
              <Plus /> Add medicine
            </button>
          </div>
          {review.warnings?.map((warning: string, index: number) => (
            <p className="notice" key={index}>
              <AlertTriangle /> {warning}
            </p>
          ))}
          <div className="review-list">
            {review.items.map((item: Any, index: number) => (
              <fieldset className="review-card" key={index}>
                <legend>
                  Medicine {index + 1}{" "}
                  {item.confidence && (
                    <span className="badge warn">
                      Gemini confidence: {item.confidence}
                    </span>
                  )}
                </legend>
                {item.uncertainty && (
                  <p className="fine">Gemini noted: {item.uncertainty}</p>
                )}
                <div className="form-grid">
                  {field(item, index, "name", "Medicine name", "text", true, "e.g. Metformin")}
                  {field(item, index, "generic_name", "Generic name (optional)")}
                  {field(item, index, "strength", "Strength", "text", true, "e.g. 500 mg (or N/A if unprinted)")}
                  {field(item, index, "dose_quantity", "Amount per dose", "number", true, "e.g. 1")}
                  {choiceField(item, index, "dosage_form", "Medicine form", DOSAGE_FORMS.filter((x) => x !== "Other"))}
                  {choiceField(item, index, "dose_unit", "Dose unit", DOSE_UNITS, true)}
                  {choiceField(item, index, "route", "How it is taken", ROUTES.filter((x) => x !== "Other"))}
                  {choiceField(item, index, "frequency", "How often", FREQUENCIES)}
                  <div className="field">
                    <FieldLabel htmlFor={`rx-${index}-meal`} text="When to take (food timing)" />
                    <select id={`rx-${index}-meal`} value={item.meal_timing || ""} onChange={(e) => update(index, "meal_timing", e.target.value)}>
                      <option value="">Anytime / not specified</option>
                      {MEAL_TIMINGS.map((opt) => <option key={opt} value={opt}>{opt}</option>)}
                    </select>
                  </div>
                  <div className="field">
                    <FieldLabel htmlFor={`rx-${index}-recurrence`} text="Schedule pattern" />
                    <select id={`rx-${index}-recurrence`} value={item.recurrence || ""} onChange={(e) => update(index, "recurrence", e.target.value)}>
                      <option value="">No schedule yet</option><option value="daily">Every day</option><option value="weekdays">Selected weekdays</option><option value="one_time">One time</option>
                    </select>
                  </div>
                  {(item.recurrence || item.schedule_times_text?.trim()) && (
                    <div className="field full">
                      <FieldLabel htmlFor={`rx-${index}-time-0`} text="Confirmed dose time(s)" required />
                      <div className="quick-pills">
                        {[
                          ["Morning 08:00", "08:00"],
                          ["Afternoon 13:00", "13:00"],
                          ["Evening 18:00", "18:00"],
                          ["Night 21:00", "21:00"],
                        ].map(([label, clock]) => (
                          <button type="button" key={clock} onClick={() => addPresetTime(item, index, clock)}>
                            + {label}
                          </button>
                        ))}
                      </div>
                      {(scheduleTimes(item).length ? scheduleTimes(item) : [""]).map((doseTime: string, timeIndex: number) => (
                        <div className="time-row" key={timeIndex}>
                          <div className="field">
                            <FieldLabel htmlFor={`rx-${index}-time-${timeIndex}`} text={`Dose ${timeIndex + 1} time`} />
                            <input id={`rx-${index}-time-${timeIndex}`} type="time" value={doseTime} onChange={(e) => setScheduleTime(item, index, timeIndex, e.target.value)} />
                          </div>
                          {scheduleTimes(item).length > 0 && (
                            <button type="button" className="secondary" onClick={() => update(index, "schedule_times_text", scheduleTimes(item).filter((_: string, i: number) => i !== timeIndex).join(", "))}>
                              Remove
                            </button>
                          )}
                        </div>
                      ))}
                      {scheduleTimes(item).length < 8 && (
                        <div>
                          <button type="button" className="secondary" onClick={() => update(index, "schedule_times_text", [...scheduleTimes(item), ""].join(", "))}>
                            Add another time
                          </button>
                        </div>
                      )}
                    </div>
                  )}
                  {item.schedule_times_text?.trim() && !item.recurrence && <p className="fine full">Choose a schedule pattern for these times, or clear the times to save without a schedule.</p>}
                  {item.recurrence && !item.schedule_times_text?.trim() && <p className="fine full">Choose at least one exact dose time above, or select No schedule yet.</p>}
                  {Number(item.dose_quantity) <= 0 && <p className="fine full">Dose quantity must be greater than zero.</p>}
                  {/^(?:daily|once daily|twice daily|three times daily|weekly)$/.test(reviewedChoice(item, "dosage_form").toLowerCase()) && <p className="fine full">Choose the medicine form here. “Daily” belongs under How often.</p>}
                  {/^\d+(?:\.\d+)?$/.test(reviewedChoice(item, "dose_unit")) && <p className="fine full">Choose a dose unit such as tablet, capsule, or mL. A number belongs under Amount per dose.</p>}
                  {item.recurrence === "weekdays" && <fieldset className="full weekdays">
                    <legend>Choose the scheduled weekdays</legend>
                    {["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"].map((day, dayIndex) => <label className="check" key={day}>
                      <input type="checkbox" checked={(item.weekdays || []).includes(dayIndex)} onChange={(e) => update(index, "weekdays", e.target.checked ? [...(item.weekdays || []), dayIndex].sort() : (item.weekdays || []).filter((value: number) => value !== dayIndex))} />{day}
                    </label>)}
                  </fieldset>}
                  {(item.source_text || item.timing || item.duration) && (
                    <div className="scan-summary full">
                      {item.source_text && <span><b>Scanned line:</b> {item.source_text}</span>}
                      {(item.timing || item.duration) && (
                        <span>
                          {item.timing ? `Written timing: ${item.timing}` : ""}
                          {item.timing && item.duration ? " · " : ""}
                          {item.duration ? `Duration: ${item.duration}` : ""}
                        </span>
                      )}
                    </div>
                  )}
                  {(medicines.data || []).some((m: Any) => m.name.toLowerCase() === item.name.toLowerCase() && m.strength === item.strength) && <div className="field full">
                    <FieldLabel htmlFor={`rx-${index}-dup`} text="Existing medicine found" required />
                    <select id={`rx-${index}-dup`} value={item.duplicate_action || ""} onChange={(e) => update(index, "duplicate_action", e.target.value)}>
                      <option value="">Choose an action</option><option value="update">Update existing medicine</option><option value="create">Keep a separate medicine</option>
                    </select>
                  </div>}
                  {item.duplicate_action === "update" && (medicines.data || []).filter((m: Any) => m.name.toLowerCase() === item.name.toLowerCase() && m.strength === item.strength).length > 1 && <div className="field full">
                    <FieldLabel htmlFor={`rx-${index}-dupid`} text="Medicine record to update" required />
                    <select id={`rx-${index}-dupid`} value={item.existing_medication_id || ""} onChange={(e) => update(index, "existing_medication_id", Number(e.target.value))}>
                      <option value="">Choose record</option>
                      {(medicines.data || []).filter((m: Any) => m.name.toLowerCase() === item.name.toLowerCase() && m.strength === item.strength).map((m: Any) => <option value={m.id} key={m.id}>{m.name} · {m.strength} · #{m.id}</option>)}
                    </select>
                  </div>}
                  <div className="field">
                    <FieldLabel htmlFor={`rx-${index}-start`} text="Start date" required />
                    <div className="date-with-today">
                      <input
                        id={`rx-${index}-start`}
                        type="date"
                        required
                        value={item.start_date}
                        onChange={(e) => update(index, "start_date", e.target.value)}
                      />
                      <button type="button" className="secondary" onClick={() => update(index, "start_date", todayIso())}>
                        Today
                      </button>
                    </div>
                  </div>
                  <div className="field">
                    <FieldLabel htmlFor={`rx-${index}-end`} text="End date (optional)" />
                    <input
                      id={`rx-${index}-end`}
                      type="date"
                      value={item.end_date || ""}
                      onChange={(e) => update(index, "end_date", e.target.value || null)}
                    />
                  </div>
                  <div className="field full">
                    <FieldLabel htmlFor={`rx-${index}-notes`} text="Other instructions" />
                    <textarea
                      id={`rx-${index}-notes`}
                      placeholder="Any extra notes (optional)"
                      value={item.instructions}
                      onChange={(e) => update(index, "instructions", e.target.value)}
                    />
                  </div>
                </div>
                <button
                  className="danger-link"
                  onClick={() =>
                    setReview({
                      ...review,
                      items: review.items.filter(
                        (_: Any, i: number) => i !== index,
                      ),
                    })
                  }
                >
                  Remove this candidate
                </button>
              </fieldset>
            ))}
          </div>
          {!review.items.length && (
            <Empty text="No candidate was readable. Add a medicine manually or use a clearer image." />
          )}
          {missingSummary.length > 0 && (
            <div className="missing-hint" role="status">
              Required before confirming — {missingSummary.join(" · ")}
            </div>
          )}
          <div className="modal-actions">
            <span className="fine">
              Confirmed times create schedules. Leave times empty to save a medicine without a schedule.
            </span>
            <button
              className="primary"
              disabled={!valid || confirm.isPending}
              onClick={() => confirm.mutate()}
            >
              {confirm.isPending
                ? "Saving reviewed medicines…"
                : "Confirm and add medicines"}
            </button>
          </div>
        </section>
      )}
    </>
  );
}

function Assistant() {
  const qc = useQueryClient(),
    conversations = q("conversations", "/api/conversations"),
    [active, setActive] = useState<number | undefined>(),
    [text, setText] = useState(
      () => sessionStorage.getItem("medimate_question") || "",
    );
  useEffect(() => {
    sessionStorage.removeItem("medimate_question");
  }, []);
  const messages = useQuery({
    queryKey: ["messages" + active],
    queryFn: () => api(`/api/conversations/${active}`),
    enabled: !!active,
  });
  const { show, message } = useToast();
  const [pending, setPending] = useState("");
  const consent = q("consent", "/api/consent");
  const endRef = React.useRef<HTMLDivElement>(null);
  const send = useMutation({
    mutationFn: (question: string) =>
      api("/api/chat", {
        method: "POST",
        body: JSON.stringify({ message: question, conversation_id: active }),
      }),
    onMutate: (question) => {
      setPending(question);
      setText("");
    },
    onSettled: () => setPending(""),
    onSuccess: (r) => {
      setActive(r.conversation.id);
      qc.invalidateQueries({ queryKey: ["conversations"] });
      qc.invalidateQueries({ queryKey: ["messages" + r.conversation.id] });
    },
    onError: (e: any, question) => {
      setText(question);
      show(e.message);
    },
  });
  const delConv = useMutation({
    mutationFn: (id: number) => api(`/api/conversations/${id}`, { method: "DELETE" }),
    onSuccess: (_, id) => {
      if (active === id) setActive(undefined);
      void qc.invalidateQueries({ queryKey: ["conversations"] });
    },
  });
  useEffect(() => {
    endRef.current?.scrollIntoView({ behavior: "smooth", block: "end" });
  }, [messages.data, pending]);
  const ask = (question: string) => {
    if (question.trim() && !send.isPending) send.mutate(question.trim());
  };
  const examples = [
    "What medicines am I taking?",
    "What is Metformin generally used for?",
    "What should I do if I miss a dose?",
  ];
  return (
    <>
      <PageHead
        title="AI assistant"
        description="Ask general questions about medicines, or about your own plan when personalised answers are on."
      />
      {consent.data && !consent.data.personal_context && (
        <div className="hint-banner">
          <Settings size={16} /> Personalised answers are off, so the assistant can't see your medicines.{" "}
          <NavLink to="/settings">Turn on in Settings →</NavLink>
        </div>
      )}
      <div className="assistant-layout">
        <aside className="chat-list">
          <button className="primary wide" onClick={() => setActive(undefined)}>
            <Plus /> New conversation
          </button>
          <h3>History</h3>
          {conversations.data && !conversations.data.length && (
            <p className="fine">Your past conversations will appear here.</p>
          )}
          {(conversations.data || []).map((c: Any) => (
            <div className="chat-item-row" key={c.id}>
              <button
                className={active === c.id ? "active" : ""}
                onClick={() => setActive(c.id)}
              >
                {c.title}
              </button>
              <button
                type="button"
                className="chat-del"
                title="Delete conversation"
                onClick={() => delConv.mutate(c.id)}
              >
                <Trash2 size={14} />
              </button>
            </div>
          ))}
        </aside>
        <section className="chat-card">
          <div className="chat-mobile-bar">
            <button type="button" className="secondary" onClick={() => setActive(undefined)}>
              <Plus size={14} /> New
            </button>
            <select
              aria-label="Conversation history"
              value={active ?? ""}
              onChange={(e) => setActive(e.target.value ? Number(e.target.value) : undefined)}
            >
              <option value="">New conversation</option>
              {(conversations.data || []).map((c: Any) => (
                <option key={c.id} value={c.id}>{c.title}</option>
              ))}
            </select>
            {active && (
              <button type="button" className="chat-del" title="Delete conversation" onClick={() => delConv.mutate(active)}>
                <Trash2 size={15} />
              </button>
            )}
          </div>
          <div className="chat-notice">
            <ShieldCheck /> AI can provide general medication information, not
            diagnosis or dose changes. In an emergency, contact local emergency
            services.
          </div>
          <div className="messages">
            {active && messages.isLoading ? (
              <Loading />
            ) : active || pending ? (
              (active ? messages.data || [] : []).map((m: Any) => (
                <div className={"message " + m.role} key={m.id}>
                  <b>{m.role === "user" ? "You" : "MediMate AI"}</b>
                  {m.role === "user" ? <p>{m.content}</p> : <RichText text={m.content} />}
                </div>
              ))
            ) : (
              <div className="chat-empty">
                <Bot />
                <h2>Ask a medication question</h2>
                <p>Try one of these, or type your own below:</p>
                <div className="suggestions">
                  {examples.map((e) => (
                    <button key={e} type="button" onClick={() => ask(e)}>
                      {e}
                    </button>
                  ))}
                </div>
              </div>
            )}
            {pending && (
              <>
                <div className="message user">
                  <b>You</b>
                  <p>{pending}</p>
                </div>
                <div className="message assistant thinking">
                  <b>MediMate AI</b>
                  <p>
                    <span className="dots"><i /><i /><i /></span> Thinking…
                  </p>
                </div>
              </>
            )}
            {message && <ErrorBox error={{ message }} />}
            <div ref={endRef} />
          </div>
          <form
            className="chat-input"
            onSubmit={(e) => {
              e.preventDefault();
              ask(text);
            }}
          >
            <textarea
              value={text}
              onChange={(e) => setText(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === "Enter" && !e.shiftKey) {
                  e.preventDefault();
                  ask(text);
                }
              }}
              placeholder="Ask a health or medication question… (Enter to send)"
            />
            <button className="primary" disabled={send.isPending}>
              {send.isPending ? "Sending…" : "Send"}
            </button>
          </form>
        </section>
      </div>
    </>
  );
}

// Minimal, safe Markdown rendering for assistant replies (no HTML injection).
function inline(text: string) {
  return text.split(/(\*\*[^*]+\*\*)/g).map((part, i) =>
    /^\*\*[^*]+\*\*$/.test(part) ? <strong key={i}>{part.slice(2, -2)}</strong> : part.replace(/(^|\s)\*(\S[^*]*)\*/g, "$1$2"),
  );
}
function RichText({ text }: { text: string }) {
  const blocks: React.ReactNode[] = [];
  let list: { ordered: boolean; items: string[] } | null = null;
  const flush = () => {
    if (!list) return;
    const Tag = list.ordered ? "ol" : "ul";
    blocks.push(<Tag key={blocks.length}>{list.items.map((t, i) => <li key={i}>{inline(t)}</li>)}</Tag>);
    list = null;
  };
  for (const raw of text.split("\n")) {
    const line = raw.trim();
    const bullet = line.match(/^[-*•]\s+(.*)/);
    const numbered = line.match(/^\d+[.)]\s+(.*)/);
    if (bullet || numbered) {
      const ordered = !!numbered;
      if (!list || list.ordered !== ordered) { flush(); list = { ordered, items: [] }; }
      list.items.push((bullet || numbered)![1]);
      continue;
    }
    flush();
    if (!line) continue;
    const heading = line.match(/^#{1,6}\s+(.*)/);
    blocks.push(heading ? <h4 key={blocks.length}>{inline(heading[1])}</h4> : <p key={blocks.length}>{inline(line)}</p>);
  }
  flush();
  return <div className="rich">{blocks}</div>;
}

function Safety() {
  const nav = useNavigate();
  const data = q("safety", "/api/safety");
  const medicines = q("medications", "/api/medications");
  const [labelInfo, setLabelInfo] = useState<Any | null>(null);
  const [labelLoading, setLabelLoading] = useState(false);
  const openLabel = async (medicine: Any) => {
    setLabelLoading(true);
    try { setLabelInfo({ ...(await api(`/api/medications/${medicine.id}/label-information`)), medicine: medicine.name }); }
    catch { setLabelInfo({ medicine: medicine.name, status: "unavailable", text: "Verified side-effect information unavailable." }); }
    finally { setLabelLoading(false); }
  };
  if (data.isLoading) return <Loading />;
  if (data.isError) return <ErrorBox error={data.error} retry={data.refetch} />;
  const x = data.data;
  return (
    <>
      <PageHead
        title="Safety centre"
        description="Quick checks on your medicine list. Always confirm with your doctor or pharmacist."
      >
        <button
          className="primary"
          onClick={() => {
            sessionStorage.setItem(
              "medimate_question",
              "Review my current medicines for possible side effects and allergy concerns, considering my recorded age and conditions. Explain missing information and limitations; do not change my treatment.",
            );
            nav("/assistant");
          }}
        >
          <Bot /> Ask AI about my medicines
        </button>
      </PageHead>
      <section className="safety-grid">
        <SafetyCard
          ok={!x.allergy_name_matches.length}
          title="Allergy check"
          body={
            x.allergy_name_matches.length
              ? "Possible match: " + x.allergy_name_matches.map((z: Any) => `${z.medicine} and your ${z.allergy} allergy`).join("; ") + ". Please check with your pharmacist."
              : "None of your medicine names match an allergy on your profile."
          }
        />
        <SafetyCard
          ok={!x.duplicate_ingredients.length}
          title="Duplicate medicines"
          body={
            x.duplicate_ingredients.length
              ? "These may contain the same ingredient: " + x.duplicate_ingredients.map((z: string[]) => z.join(" and ")).join("; ") + "."
              : "No two active medicines share the same generic name."
          }
        />
        <article className="card safety-card wide-card">
          <div className="safety-icon info"><BookOpen /></div>
          <div>
            <h2>Side-effect information</h2>
            <p>Select a medicine to look up its official FDA label summary.</p>
            <div className="chip-row">
              {(medicines.data || []).filter((medicine: Any) => medicine.status === "active").map((medicine: Any) => (
                <button
                  key={medicine.id}
                  className={"chip" + (labelInfo?.medicine === medicine.name ? " selected" : "")}
                  disabled={labelLoading}
                  onClick={() => openLabel(medicine)}
                >
                  {medicine.name}
                </button>
              ))}
            </div>
            {labelLoading && <p className="fine">Looking up label…</p>}
            {labelInfo && !labelLoading && (
              <div className="label-result">
                <b>{labelInfo.medicine}</b>
                <p>{labelInfo.status === "unavailable" ? "No official label summary was found for this medicine name." : labelInfo.text}</p>
                {labelInfo?.source && <a href={labelInfo.source} target="_blank" rel="noopener noreferrer">Read the full label on DailyMed →</a>}
              </div>
            )}
          </div>
        </article>
        <article className="card safety-card wide-card muted-card">
          <div className="safety-icon info"><AlertTriangle /></div>
          <div>
            <h2>What MediMate does not check</h2>
            <p>Drug-to-drug interactions are not checked automatically. A clear result above does not mean a combination is safe. {x.disclaimer}</p>
          </div>
        </article>
      </section>
    </>
  );
}
function SafetyCard({
  title,
  ok,
  body,
}: {
  title: string;
  ok: boolean;
  body: string;
}) {
  return (
    <article className="card safety-card">
      <div className={"safety-icon " + (ok ? "good" : "warn")}>{ok ? <Check /> : <AlertTriangle />}</div>
      <div>
        <h2>{title}</h2>
        <span className={"badge " + (ok ? "good" : "warn")}>{ok ? "No issues found" : "Please review"}</span>
        <p>{body}</p>
      </div>
    </article>
  );
}

function Knowledge() {
  const qc = useQueryClient(),
    docs = q("docs", "/api/knowledge"),
    [file, setFile] = useState<File | null>(null),
    [title, setTitle] = useState("");
  const add = useMutation({
    mutationFn: () => {
      if (!file) throw new Error("Choose a TXT or Markdown document");
      const body = new FormData();
      body.append("file", file);
      body.append("title", title);
      return api("/api/knowledge", { method: "POST", body });
    },
    onSuccess: () => {
      setFile(null);
      setTitle("");
      qc.invalidateQueries({ queryKey: ["docs"] });
    },
  });
  const del = useMutation({
    mutationFn: (id: number) =>
      api(`/api/knowledge/${id}`, { method: "DELETE" }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["docs"] }),
  });
  return (
    <>
      <PageHead
        title="Knowledge base"
        description="Upload your own notes (for example, advice from your doctor). The AI assistant can refer to them when you allow it in Settings."
      />
      <section className="upload-doc card">
        <div>
          <h2>Add a document</h2>
          <p>Text (.txt) or Markdown (.md) files, up to 2 MB.</p>
        </div>
        <input
          value={title}
          onChange={(e) => setTitle(e.target.value)}
          placeholder="Document title (optional)"
        />
        <label className="file-pick">
          <input
            type="file"
            accept=".txt,.md,.markdown,text/plain,text/markdown"
            onChange={(e) => setFile(e.target.files?.[0] || null)}
          />
          <BookOpen size={16} /> {file ? file.name : "Choose file"}
        </label>
        <button
          className="primary"
          onClick={() => add.mutate()}
          disabled={add.isPending || !file}
        >
          {add.isPending ? "Uploading…" : "Upload document"}
        </button>
      </section>
      {add.isError && <ErrorBox error={add.error} />}
      <section className="documents">
        {docs.isLoading ? (
          <Loading />
        ) : !docs.data?.length ? (
          <Empty text="No documents yet. Upload a note above and it will appear here." />
        ) : (
          docs.data.map((x: Any) => (
            <article className="card doc" key={x.id}>
              <BookOpen />
              <div>
                <h2>{x.title}</h2>
                <p>
                  {x.kind === "markdown" ? "Markdown" : "Text"} · added {new Date(x.created_at).toLocaleDateString()}
                </p>
              </div>
              <button className="danger-link" onClick={() => del.mutate(x.id)}>
                Delete
              </button>
            </article>
          ))
        )}
      </section>
    </>
  );
}

function timezones(current: string) {
  let all: string[] = [];
  try {
    all = (Intl as any).supportedValuesOf?.("timeZone") || [];
  } catch {}
  if (!all.length) all = ["Asia/Kolkata", "UTC", "Europe/London", "America/New_York"];
  return all.includes(current) ? all : [current, ...all];
}
function Profile() {
  const qc = useQueryClient(),
    me = q("me", "/api/auth/me"),
    profile = q("profile", "/api/profile"),
    allergies = q("allergies", "/api/allergies"),
    conditions = q("conditions", "/api/conditions");
  const [form, setForm] = useState({ full_name: "", date_of_birth: "", timezone: "Asia/Kolkata" });
  const [dirty, setDirty] = useState(false);
  const [name, setName] = useState(""),
    [reaction, setReaction] = useState(""),
    [condition, setCondition] = useState("");
  useEffect(() => {
    if (profile.data && !dirty) {
      setForm({
        full_name: profile.data.full_name || "",
        date_of_birth: profile.data.date_of_birth || "",
        timezone: profile.data.timezone || "Asia/Kolkata",
      });
    }
  }, [profile.data, dirty]);
  const save = useMutation({
    mutationFn: () =>
      api("/api/profile", {
        method: "PUT",
        body: JSON.stringify({
          full_name: form.full_name,
          date_of_birth: form.date_of_birth || null,
          timezone: form.timezone,
        }),
      }),
    onSuccess: () => {
      setDirty(false);
      void qc.invalidateQueries({ queryKey: ["profile"] });
      void qc.invalidateQueries({ queryKey: ["me"] });
      void qc.invalidateQueries({ queryKey: ["doses"] });
      void qc.invalidateQueries({ queryKey: ["dashboard"] });
    },
  });
  const addAllergy = useMutation({
    mutationFn: () =>
      api("/api/allergies", {
        method: "POST",
        body: JSON.stringify({ name, reaction }),
      }),
    onSuccess: () => {
      setName("");
      setReaction("");
      void qc.invalidateQueries({ queryKey: ["allergies"] });
      void qc.invalidateQueries({ queryKey: ["safety"] });
    },
  });
  const addCondition = useMutation({
    mutationFn: () =>
      api("/api/conditions", {
        method: "POST",
        body: JSON.stringify({ name: condition }),
      }),
    onSuccess: () => {
      setCondition("");
      void qc.invalidateQueries({ queryKey: ["conditions"] });
      void qc.invalidateQueries({ queryKey: ["safety"] });
    },
  });
  const updateNamedRecord = (kind: "allergies" | "conditions", id: number, recordName: string, detail: string) =>
    api(`/api/${kind}/${id}`, { method: "PUT", body: JSON.stringify({ name: recordName, ...(kind === "allergies" ? { reaction: detail } : { notes: detail }) }) })
      .then(() => {
        void qc.invalidateQueries({ queryKey: [kind] });
        void qc.invalidateQueries({ queryKey: ["safety"] });
      });
  if (profile.isLoading) return <Loading />;
  if (profile.isError)
    return <ErrorBox error={profile.error} retry={profile.refetch} />;
  return (
    <>
      <PageHead
        title="My profile"
        description="Your details, allergies and conditions. Only you can see them."
      />
      <section className="grid-two">
        <article className="card">
          <h2>Your details</h2>
          <form
            className="form-grid"
            onSubmit={(e) => {
              e.preventDefault();
              save.mutate();
            }}
          >
            {me.data?.email && (
              <div className="field full">
                <FieldLabel htmlFor="prof-email" text="Account email" />
                <input id="prof-email" value={me.data.email} readOnly disabled />
              </div>
            )}
            <div className="field full">
              <FieldLabel htmlFor="prof-name" text="Full name" />
              <input
                id="prof-name"
                value={form.full_name}
                onChange={(e) => {
                  setDirty(true);
                  setForm({ ...form, full_name: e.target.value });
                }}
              />
            </div>
            <div className="field">
              <FieldLabel htmlFor="prof-dob" text="Date of birth" />
              <input
                id="prof-dob"
                type="date"
                value={form.date_of_birth}
                onChange={(e) => {
                  setDirty(true);
                  setForm({ ...form, date_of_birth: e.target.value });
                }}
              />
            </div>
            <div className="field">
              <FieldLabel htmlFor="prof-tz" text="Time zone" />
              <select
                id="prof-tz"
                value={form.timezone}
                onChange={(e) => {
                  setDirty(true);
                  setForm({ ...form, timezone: e.target.value });
                }}
              >
                {timezones(form.timezone).map((z) => (
                  <option key={z} value={z}>{z.replace(/_/g, " ")}</option>
                ))}
              </select>
            </div>
            <div className="save-row full">
              <button className="primary" disabled={save.isPending}>
                {save.isPending ? "Saving…" : "Save profile"}
              </button>
              {save.isSuccess && !save.isPending && !dirty && <span className="saved"><Check size={16} /> Profile saved.</span>}
            </div>
            {save.isError && <div className="full"><ErrorBox error={save.error} /></div>}
          </form>
        </article>
        <article className="card">
          <div className="safety-icon good"><ShieldCheck /></div>
          <h2>Your privacy</h2>
          <p>
            Your medicines, allergies, conditions and schedule are private to
            your account.
          </p>
          <p className="fine">
            The AI assistant only sees what you allow in{" "}
            <NavLink to="/settings">Settings</NavLink>.
          </p>
        </article>
      </section>
      <section className="grid-two lower">
        <RecordList
          title="Allergies"
          items={allergies.data || []}
          empty="No allergies recorded."
          onAdd={() => name.trim() && addAllergy.mutate()}
          detailKey="reaction"
          detailLabel="Reaction"
          onUpdate={(id, recordName, detail) => updateNamedRecord("allergies", id, recordName, detail)}
          add={
            <div className="inline-form">
              <input
                required
                placeholder="Allergy name"
                value={name}
                onChange={(e) => setName(e.target.value)}
              />
              <input
                placeholder="Reaction (optional)"
                value={reaction}
                onChange={(e) => setReaction(e.target.value)}
              />
              <button className="primary" disabled={addAllergy.isPending}>Add</button>
            </div>
          }
          error={addAllergy.isError ? addAllergy.error.message : ""}
          onDelete={(id) =>
            api("/api/allergies/" + id, { method: "DELETE" }).then(() => {
              void qc.invalidateQueries({ queryKey: ["allergies"] });
              void qc.invalidateQueries({ queryKey: ["safety"] });
            })
          }
        />
        <RecordList
          title="Medical conditions"
          items={conditions.data || []}
          empty="No conditions recorded."
          onAdd={() => condition.trim() && addCondition.mutate()}
          detailKey="notes"
          detailLabel="Notes"
          onUpdate={(id, recordName, detail) => updateNamedRecord("conditions", id, recordName, detail)}
          add={
            <div className="inline-form">
              <input
                required
                placeholder="Condition name"
                value={condition}
                onChange={(e) => setCondition(e.target.value)}
              />
              <button className="primary" disabled={addCondition.isPending}>Add</button>
            </div>
          }
          error={addCondition.isError ? addCondition.error.message : ""}
          onDelete={(id) =>
            api("/api/conditions/" + id, { method: "DELETE" }).then(() => {
              void qc.invalidateQueries({ queryKey: ["conditions"] });
              void qc.invalidateQueries({ queryKey: ["safety"] });
            })
          }
        />
      </section>
    </>
  );
}
function RecordList({
  title,
  items,
  empty,
  add,
  onAdd,
  onDelete,
  detailKey,
  detailLabel,
  onUpdate,
  error,
}: {
  title: string;
  items: Any[];
  empty: string;
  add: React.ReactNode;
  onAdd: () => void;
  onDelete: (id: number) => Promise<unknown>;
  detailKey: "reaction" | "notes";
  detailLabel: string;
  onUpdate: (id: number, name: string, detail: string) => Promise<unknown>;
  error: string;
}) {
  const [editing, setEditing] = useState<Any | null>(null);
  const [operationError, setOperationError] = useState("");
  const [busy, setBusy] = useState(false);
  const remove = async (id: number) => {
    setBusy(true); setOperationError("");
    try { await onDelete(id); } catch (e: any) { setOperationError(e.message || "Could not remove this record"); }
    finally { setBusy(false); }
  };
  const save = async (e: FormEvent) => {
    e.preventDefault(); if (!editing) return;
    setBusy(true); setOperationError("");
    try { await onUpdate(editing.id, editing.name, editing[detailKey] || ""); setEditing(null); }
    catch (e: any) { setOperationError(e.message || "Could not update this record"); }
    finally { setBusy(false); }
  };
  return (
    <article className="card">
      <div className="card-title">
        <h2>{title}</h2>
      </div>
      {items.length ? (
        items.map((x) => (
          <div className="record" key={x.id}>
            {editing && editing.id === x.id ? (
              <form className="form-grid" onSubmit={save}>
                <label>Name<input required maxLength={180} value={editing.name} onChange={e => setEditing({ ...editing, name: e.target.value })} /></label>
                <label>{detailLabel}<input maxLength={detailKey === "notes" ? 2000 : 250} value={editing[detailKey] || ""} onChange={e => setEditing({ ...editing, [detailKey]: e.target.value })} /></label>
                <button className="primary" disabled={busy}>Save</button><button type="button" disabled={busy} onClick={() => setEditing(null)}>Cancel</button>
              </form>
            ) : (
              <>
                <div><b>{x.name}</b><p>{x[detailKey]}</p></div>
                <button disabled={busy} onClick={() => { setOperationError(""); setEditing({ ...x }); }}>Edit</button>
                <button className="danger-link" disabled={busy} onClick={() => void remove(x.id)}>Remove</button>
              </>
            )}
          </div>
        ))
      ) : (
        <Empty text={empty} />
      )}
      {(error || operationError) && <ErrorBox error={{ message: operationError || error }} />}
      <form
        onSubmit={(e) => {
          e.preventDefault();
          onAdd();
        }}
      >
        {add}
      </form>
    </article>
  );
}

const CONSENT_CATEGORIES = [
  ["medications", "My medicines", "Names, strengths and doses"],
  ["schedule", "My schedule", "Planned dose times"],
  ["doses", "Dose history", "What you have taken, skipped or missed"],
  ["allergies", "Allergies", "Recorded allergies and reactions"],
  ["conditions", "Medical conditions", "Conditions on your profile"],
  ["profile", "Age", "Worked out from your date of birth"],
  ["stock", "Stock levels", "How much medicine you have left"],
  ["knowledge", "My documents", "Notes you uploaded to the Knowledge base"],
] as const;
function NotificationSettingsCard() {
  const qc = useQueryClient();
  const prefs = q("notif-prefs", "/api/notifications/preferences");
  const history = q("notif-history", "/api/notifications/history");
  const installPrompt = useInstallPrompt();
  const nativeAndroid = isAndroidWebView();
  const [form, setForm] = useState({
    enabled: true,
    due_reminders: true,
    overdue_reminders: true,
    missed_reminders: true,
    low_stock_reminders: true,
    lead_minutes: 0,
    quiet_hours_enabled: false,
    quiet_start: "22:00",
    quiet_end: "07:00",
  });
  const [currentEndpoint, setCurrentEndpoint] = useState("");
  const [pushBusy, setPushBusy] = useState(false);
  const [pushError, setPushError] = useState("");
  const [testNotice, setTestNotice] = useState("");
  const [savedFlag, setSavedFlag] = useState(false);

  useEffect(() => {
    if (!prefs.data) return;
    setForm({
      enabled: !!prefs.data.enabled,
      due_reminders: !!prefs.data.due_reminders,
      overdue_reminders: !!prefs.data.overdue_reminders,
      missed_reminders: !!prefs.data.missed_reminders,
      low_stock_reminders: !!prefs.data.low_stock_reminders,
      lead_minutes: Number(prefs.data.lead_minutes ?? 0),
      quiet_hours_enabled: !!prefs.data.quiet_hours_enabled,
      quiet_start: prefs.data.quiet_start || "22:00",
      quiet_end: prefs.data.quiet_end || "07:00",
    });
  }, [prefs.data]);

  useEffect(() => {
    if (nativeAndroid || !("serviceWorker" in navigator) || !("PushManager" in window)) return;
    navigator.serviceWorker.ready
      .then((reg) => reg.pushManager.getSubscription())
      .then((sub) => setCurrentEndpoint(sub?.endpoint || ""))
      .catch(() => undefined);
  }, [nativeAndroid]);

  const buildPayload = () => ({
    enabled: form.enabled,
    due_reminders: form.due_reminders,
    overdue_reminders: form.overdue_reminders,
    missed_reminders: form.missed_reminders,
    low_stock_reminders: form.low_stock_reminders,
    lead_minutes: form.lead_minutes,
    quiet_hours_enabled: form.quiet_hours_enabled,
    quiet_start: form.quiet_start,
    quiet_end: form.quiet_end,
    ntfy_enabled: false,
    ntfy_server_url: "https://ntfy.sh",
    ntfy_topic: "",
    ntfy_token: null,
    public_base_url: window.location.origin,
  });

  const savePrefs = useMutation({
    mutationFn: () =>
      api("/api/notifications/preferences", {
        method: "PUT",
        body: JSON.stringify(buildPayload()),
      }),
    onSuccess: () => {
      setSavedFlag(true);
      androidBridge()?.syncNow?.();
      void qc.invalidateQueries({ queryKey: ["notif-prefs"] });
    },
  });

  const removeSub = useMutation({
    mutationFn: (id: number) =>
      api(`/api/notifications/subscriptions/${id}`, { method: "DELETE" }),
    onSuccess: () => void qc.invalidateQueries({ queryKey: ["notif-prefs"] }),
  });

  const sendTest = useMutation({
    mutationFn: async () => {
      await api("/api/notifications/preferences", {
        method: "PUT",
        body: JSON.stringify(buildPayload()),
      });
      if (nativeAndroid && androidBridge()?.sendTestNotification) {
        androidBridge().sendTestNotification();
        return { channels: ["android-app"] };
      }
      return api("/api/notifications/test", { method: "POST" });
    },
    onSuccess: (res) => {
      const label = (res.channels || []).includes("android-app")
        ? "MediMate Android app"
        : (res.channels || []).join(" + ") || "MediMate Push";
      setTestNotice(`Test notification sent directly from ${label}.`);
      void qc.invalidateQueries({ queryKey: ["notif-prefs"] });
      void qc.invalidateQueries({ queryKey: ["notif-history"] });
    },
  });

  const enableDevicePush = async () => {
    setPushError("");
    setTestNotice("");
    if (!window.isSecureContext) {
      setPushError("Open MediMate via HTTPS to enable notifications on phones.");
      return;
    }
    if (!("serviceWorker" in navigator) || !("PushManager" in window) || typeof Notification === "undefined") {
      setPushError(
        isIosBrowser() && !isStandalonePwa()
          ? "On iPhone/iPad, tap Share → Add to Home Screen first, then open MediMate from your Home Screen."
          : "This browser does not support Web Push notifications.",
      );
      return;
    }
    const vapidKey = prefs.data?.vapid_public_key;
    if (!vapidKey) {
      setPushError("Server push key is still loading. Try again in a moment.");
      return;
    }
    setPushBusy(true);
    try {
      const permission = await Notification.requestPermission();
      if (permission !== "granted") {
        setPushError("Notification permission was not granted in browser settings.");
        return;
      }
      const reg = await navigator.serviceWorker.register("/sw.js");
      await navigator.serviceWorker.ready;
      let sub = await reg.pushManager.getSubscription();
      if (!sub) {
        sub = await reg.pushManager.subscribe({
          userVisibleOnly: true,
          applicationServerKey: urlBase64ToUint8Array(vapidKey),
        });
      }
      const json = sub.toJSON();
      await api("/api/notifications/subscriptions", {
        method: "POST",
        body: JSON.stringify({
          endpoint: sub.endpoint,
          keys: json.keys || {},
          device_label: detectDeviceLabel(),
        }),
      });
      setCurrentEndpoint(sub.endpoint);
      void qc.invalidateQueries({ queryKey: ["notif-prefs"] });
    } catch (err: any) {
      setPushError(err?.message || "Could not enable device notifications.");
    } finally {
      setPushBusy(false);
    }
  };

  const disableDevicePush = async () => {
    setPushError("");
    setPushBusy(true);
    try {
      if ("serviceWorker" in navigator) {
        const reg = await navigator.serviceWorker.ready;
        const sub = await reg.pushManager.getSubscription();
        if (sub) {
          await api("/api/notifications/unsubscribe", {
            method: "POST",
            body: JSON.stringify({ endpoint: sub.endpoint }),
          });
          await sub.unsubscribe();
        }
      }
      setCurrentEndpoint("");
      void qc.invalidateQueries({ queryKey: ["notif-prefs"] });
    } catch (err: any) {
      setPushError(err?.message || "Could not unsubscribe this device.");
    } finally {
      setPushBusy(false);
    }
  };

  const subscriptions = prefs.data?.subscriptions || [];
  const thisDeviceSubscribed = Boolean(
    currentEndpoint && subscriptions.some((s: Any) => s.endpoint === currentEndpoint),
  );
  const iosNeedsHomeScreen = isIosBrowser() && !isStandalonePwa();
  const perm = typeof Notification !== "undefined" ? Notification.permission : "unsupported";

  return (
    <article className="card">
      <Bell />
      <h2>Phone &amp; smartwatch alerts</h2>
      <p>
        Get due, overdue, missed-dose, and low-stock notifications on Android,
        iPhone, Wear OS, Galaxy Watch, and Apple Watch — with one-tap{" "}
        <b>Mark Taken</b> and <b>Skip</b> actions.
      </p>

      <label className="notif-switch">
        <input
          type="checkbox"
          checked={form.enabled}
          onChange={(e) => {
            setSavedFlag(false);
            setForm({ ...form, enabled: e.target.checked });
          }}
        />
        <span /> Enable medication reminders
      </label>

      <div className={"consent-list" + (form.enabled ? "" : " off")}>
        <label className="check">
          <input
            type="checkbox"
            disabled={!form.enabled}
            checked={form.due_reminders}
            onChange={(e) => {
              setSavedFlag(false);
              setForm({ ...form, due_reminders: e.target.checked });
            }}
          />
          <span>
            <b>Dose due reminders</b>
            <small>Alert when a scheduled dose is coming up or due</small>
          </span>
        </label>

        {form.due_reminders && (
          <div className="notif-box">
            <label>
              Remind before dose time
              <select
                disabled={!form.enabled}
                value={form.lead_minutes}
                onChange={(e) => {
                  setSavedFlag(false);
                  setForm({ ...form, lead_minutes: Number(e.target.value) });
                }}
              >
                <option value={0}>At exact scheduled time (0 min)</option>
                <option value={5}>5 minutes before</option>
                <option value={10}>10 minutes before</option>
                <option value={15}>15 minutes before</option>
                <option value={30}>30 minutes before</option>
              </select>
            </label>
          </div>
        )}

        <label className="check">
          <input
            type="checkbox"
            disabled={!form.enabled}
            checked={form.overdue_reminders}
            onChange={(e) => {
              setSavedFlag(false);
              setForm({ ...form, overdue_reminders: e.target.checked });
            }}
          />
          <span>
            <b>Overdue follow-up</b>
            <small>Follow up once if a dose stays unconfirmed after due time</small>
          </span>
        </label>

        <label className="check">
          <input
            type="checkbox"
            disabled={!form.enabled}
            checked={form.missed_reminders}
            onChange={(e) => {
              setSavedFlag(false);
              setForm({ ...form, missed_reminders: e.target.checked });
            }}
          />
          <span>
            <b>Missed window alert</b>
            <small>Notify when an unconfirmed dose enters the missed window</small>
          </span>
        </label>

        <label className="check">
          <input
            type="checkbox"
            disabled={!form.enabled}
            checked={form.low_stock_reminders}
            onChange={(e) => {
              setSavedFlag(false);
              setForm({ ...form, low_stock_reminders: e.target.checked });
            }}
          />
          <span>
            <b>Low-stock refill alerts</b>
            <small>Daily reminder when a medicine hits its low-stock threshold</small>
          </span>
        </label>

        <label className="check">
          <input
            type="checkbox"
            disabled={!form.enabled}
            checked={form.quiet_hours_enabled}
            onChange={(e) => {
              setSavedFlag(false);
              setForm({ ...form, quiet_hours_enabled: e.target.checked });
            }}
          />
          <span>
            <b>Quiet hours</b>
            <small>Pause scheduled reminders during sleep hours (in your profile timezone)</small>
          </span>
        </label>

        {form.quiet_hours_enabled && (
          <div className="notif-box time-pair">
            <label>
              Quiet start
              <input
                type="time"
                disabled={!form.enabled}
                value={form.quiet_start}
                onChange={(e) => {
                  setSavedFlag(false);
                  setForm({ ...form, quiet_start: e.target.value });
                }}
              />
            </label>
            <label>
              Quiet end
              <input
                type="time"
                disabled={!form.enabled}
                value={form.quiet_end}
                onChange={(e) => {
                  setSavedFlag(false);
                  setForm({ ...form, quiet_end: e.target.value });
                }}
              />
            </label>
          </div>
        )}
      </div>

      <div className="notif-box">
        <h3><Smartphone size={16} /> Install on your phone</h3>
        <div className="notif-row">
          {installPrompt.ready && !installPrompt.installed && (
            <button type="button" className="secondary" onClick={() => void installPrompt.install()}>
              <Smartphone size={15} /> Install Web App
            </button>
          )}
          {installPrompt.installed && (
            <span className="pill-ok"><Check size={14} /> Installed on Home Screen</span>
          )}
        </div>
        <ol className="notif-steps">
          <li><b>Android:</b> open MediMate in Chrome and tap <b>Install Web App</b> (or menu → Add to Home screen), then tap <b>Enable on this device</b> below.</li>
          <li><b>iPhone:</b> open in Safari, tap <b>Share → Add to Home Screen</b>, open MediMate from your Home Screen icon, then tap <b>Enable on this device</b> below.</li>
        </ol>
      </div>

      {!nativeAndroid && (
        <div className="notif-box">
          <h3><Smartphone size={16} /> Direct Browser / Home Screen Push</h3>
          <div className="notif-row">
            {thisDeviceSubscribed ? (
              <span className="pill-ok"><Check size={14} /> Subscribed on this device</span>
            ) : (
              <span className="pill-warn">Not subscribed on this device</span>
            )}
            {thisDeviceSubscribed ? (
              <button type="button" className="secondary" disabled={pushBusy} onClick={disableDevicePush}>
                Disable on this device
              </button>
            ) : (
              <button type="button" className="secondary" disabled={pushBusy || !prefs.data?.vapid_public_key} onClick={enableDevicePush}>
                {pushBusy ? "Connecting…" : "Enable on this device"}
              </button>
            )}
          </div>
          {iosNeedsHomeScreen && (
            <p className="fine">
              <b>iPhone &amp; Apple Watch:</b> Open in Safari, tap <b>Share → Add to Home Screen</b>,
              then launch MediMate from your Home Screen icon to allow push notifications.
            </p>
          )}
          {!window.isSecureContext && (
            <p className="fine">
              Mobile browsers require an <b>HTTPS</b> URL (or the <b>MediMate.apk</b> Android app above) to deliver push notifications.
            </p>
          )}
          {perm === "denied" && (
            <p className="fine">Notifications are blocked in browser settings — allow notifications for MediMate and retry.</p>
          )}
          {pushError && <ErrorBox error={{ message: pushError }} />}

          {subscriptions.length > 0 && (
            <div className="device-list">
              {subscriptions.map((sub: Any) => (
                <div className="device-row" key={sub.id}>
                  <span>
                    <b>{sub.device_label || "Browser device"}</b>
                    <small>{sub.last_used_at ? `Last pushed ${new Date(sub.last_used_at).toLocaleString()}` : "Ready to receive alerts"}</small>
                  </span>
                  <button
                    type="button"
                    className="secondary"
                    title="Remove device"
                    onClick={() => removeSub.mutate(sub.id)}
                  >
                    <Trash2 size={14} /> Remove
                  </button>
                </div>
              ))}
            </div>
          )}
        </div>
      )}

      <div className="save-row">
        <button
          className="primary"
          onClick={() => {
            setTestNotice("");
            savePrefs.mutate();
          }}
          disabled={savePrefs.isPending || prefs.isLoading}
        >
          Save notification settings
        </button>
        <button
          type="button"
          className="secondary"
          onClick={() => {
            setTestNotice("");
            sendTest.mutate();
          }}
          disabled={sendTest.isPending || prefs.isLoading}
        >
          <Send size={14} /> {sendTest.isPending ? "Sending…" : "Send test alert"}
        </button>
        {savedFlag && !savePrefs.isPending && (
          <span className="saved"><Check size={16} /> Notification settings saved.</span>
        )}
        {testNotice && !sendTest.isPending && (
          <span className="saved"><Check size={16} /> {testNotice}</span>
        )}
      </div>
      {(savePrefs.isError || sendTest.isError) && (
        <ErrorBox error={savePrefs.error || sendTest.error} />
      )}

      {Array.isArray(history.data) && history.data.length > 0 && (
        <div className="notif-box">
          <h3>Recent notification log</h3>
          <div className="delivery-list">
            {history.data.slice(0, 6).map((item: Any) => (
              <div className="delivery-row" key={item.id}>
                <span>
                  <b>{item.title}</b>
                  <small>
                    {item.channel || "push"} · {item.status} · {new Date(item.sent_at).toLocaleString()}
                    {item.detail ? ` (${item.detail})` : ""}
                  </small>
                </span>
              </div>
            ))}
          </div>
        </div>
      )}
    </article>
  );
}

function SettingsPage() {
  const qc = useQueryClient(),
    consent = q("consent", "/api/consent");
  const [personalContext, setPersonalContext] = useState(false);
  const [categories, setCategories] = useState<string[]>([]);
  useEffect(() => {
    if (consent.data) {
      setPersonalContext(!!consent.data.personal_context);
      setCategories((consent.data.categories || "").split(",").filter(Boolean));
    }
  }, [consent.data]);
  const save = useMutation({
    mutationFn: () =>
      api("/api/consent", {
        method: "PUT",
        body: JSON.stringify({
          personal_context: personalContext,
          categories,
        }),
      }),
    onSuccess: () => void qc.invalidateQueries({ queryKey: ["consent"] }),
  });
  if (consent.isLoading) return <Loading />;
  if (consent.isError)
    return <ErrorBox error={consent.error} retry={consent.refetch} />;
  const toggle = (c: string) =>
    setCategories(
      categories.includes(c)
        ? categories.filter((x) => x !== c)
        : [...categories, c],
    );
  return (
    <>
      <PageHead
        title="Settings"
        description="Manage AI data sharing and phone or smartwatch notifications."
      />
      <section className="settings-grid">
        <article className="card">
          <Bot />
          <h2>Personalised AI answers</h2>
          <p>
            When this is on, the assistant can use the details you tick below to
            answer questions about you (for example “What medicines am I taking?”).
            General questions work either way.
          </p>
          <label className="switch">
            <input
              type="checkbox"
              checked={personalContext}
              onChange={(e) => setPersonalContext(e.target.checked)}
            />
            <span /> Let the assistant use my information
          </label>
          <div className={"consent-list" + (personalContext ? "" : " off")}>
            <p className="fine">
              {personalContext
                ? "Choose what the assistant may use:"
                : "Turn on the switch above to choose what the assistant may use."}
            </p>
            {CONSENT_CATEGORIES.map(([c, label, hint]) => (
              <label className="check" key={c}>
                <input
                  type="checkbox"
                  aria-label={label}
                  disabled={!personalContext}
                  checked={categories.includes(c)}
                  onChange={() => toggle(c)}
                />
                <span>
                  <b>{label}</b>
                  <small>{hint}</small>
                </span>
              </label>
            ))}
          </div>
          <div className="save-row">
            <button
              className="primary"
              onClick={() => save.mutate()}
              disabled={save.isPending}
            >
              Save settings
            </button>
            {save.isSuccess && !save.isPending && <span className="saved"><Check size={16} /> Settings saved.</span>}
          </div>
          {save.isError && <ErrorBox error={save.error} />}
          <p className="fine">You can change this at any time.</p>
        </article>
        <NotificationSettingsCard />
      </section>
    </>
  );
}

function PublicOnly() {
  return hasSession() ? <Navigate to="/" replace /> : <Auth />;
}
function ProtectedApp() {
  return hasSession() ? <Shell /> : <Navigate to="/login" replace />;
}
function App() {
  return (
    <Routes>
      <Route path="/login" element={<PublicOnly />} />
      <Route path="/*" element={<ProtectedApp />} />
    </Routes>
  );
}
function MutationNotice() {
  const [message, setMessage] = useState("");
  useEffect(() => {
    const handler = (event: Event) =>
      setMessage((event as CustomEvent<string>).detail);
    window.addEventListener("mutation-error", handler);
    return () => window.removeEventListener("mutation-error", handler);
  }, []);
  return message ? (
    <div role="alert" className="global-error">
      <span>{message}</span>
      <button onClick={() => setMessage("")}>Dismiss</button>
    </div>
  ) : null;
}
const client = new QueryClient({
  mutationCache: new MutationCache({
    onSuccess: () => {
      if (isAndroidWebView() && hasSession()) {
        androidBridge()?.syncNow?.();
      }
    },
    onError: (error) =>
      window.dispatchEvent(
        new CustomEvent("mutation-error", { detail: error.message }),
      ),
  }),
  defaultOptions: {
    queries: { staleTime: 25_000, refetchOnWindowFocus: false },
  },
});
createRoot(document.getElementById("root")!).render(
  <React.StrictMode>
    <QueryClientProvider client={client}>
      <BrowserRouter>
        <MutationNotice />
        <App />
      </BrowserRouter>
    </QueryClientProvider>
  </React.StrictMode>,
);
