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
  Settings,
  ShieldCheck,
  UserRound,
  X,
} from "lucide-react";
import { Cell, Pie, PieChart, ResponsiveContainer, Tooltip } from "recharts";
import "./styles.css";

const API = import.meta.env.VITE_API_URL || (import.meta.env.DEV ? "http://localhost:8000" : "");
type Any = Record<string, any>;
const hasSession = () => localStorage.getItem("medimate_session") === "1";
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
const dayName = (iso: string, timezone?: string) =>
  new Date(/Z$|[+-]\d{2}:\d{2}$/.test(iso) ? iso : iso + "Z")
    .toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", ...(timezone ? { timeZone: timezone } : {}) });

function Auth() {
  const nav = useNavigate();
  const { show, message } = useToast();
  const [mode, setMode] = useState<"login" | "register">("login");
  const [form, setForm] = useState({ email: "", password: "", full_name: "" });
  const login = useMutation<Any, Error, boolean>({
    mutationFn: (demo) =>
      api(demo ? "/api/auth/demo" : `/api/auth/${mode}`, {
        method: "POST",
        body: JSON.stringify(form),
      }),
    onSuccess: () => {
      client.clear();
      localStorage.setItem("medimate_session", "1");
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
  ["/schedule", "Today’s schedule", CalendarClock],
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
  if (me.isLoading) return <Loading />;
  if (me.isError) {
    localStorage.removeItem("medimate_session");
    return <Navigate to="/login" />;
  }
  return (
    <div className="shell">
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
        <button onClick={() => setOpen(true)}>
          <Menu />
        </button>
        <div className="brand small">
          <HeartPulse /> MediMate <span>AI</span>
        </div>
      </div>
      <main className="content">
        <Routes>
          <Route path="/" element={<Dashboard />} />
          <Route path="/medications" element={<Medications />} />
          <Route path="/schedule" element={<Schedule />} />
          <Route path="/stock" element={<Stock />} />
          <Route path="/scan" element={<Scanner />} />
          <Route path="/assistant" element={<Assistant />} />
          <Route path="/safety" element={<Safety />} />
          <Route path="/knowledge" element={<Knowledge />} />
          <Route path="/profile" element={<Profile />} />
          <Route path="/settings" element={<SettingsPage />} />
        </Routes>
      </main>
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
  const d = q("dashboard", "/api/dashboard");
  const me = q("me", "/api/auth/me");
  const firstName = (me.data?.full_name || "").trim().split(/\s+/)[0];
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
        description="Here is a clear view of your medication day."
      >
        <div className="quick">
          <NavLink to="/medications">
            <Plus /> Add medicine
          </NavLink>
          <NavLink to="/scan">
            <FileScan /> Scan prescription
          </NavLink>
        </div>
      </PageHead>
      {x.is_demo && (
        <div className="demo-banner">
          <AlertTriangle size={18} />
          <b>Demo account:</b> the health records shown here are sample data.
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
      <section className="grid-two">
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
          <NavLink className="text-action" to="/schedule">
            View today’s timeline →
          </NavLink>
        </article>
        <article className="card">
          <div className="card-title">
            <h2>Today's medicines</h2>
            <NavLink to="/schedule">Open schedule</NavLink>
          </div>
          {x.events.length ? (
            x.events
              .slice(0, 4)
              .map((e: Any) => <DoseRow key={e.id} event={e} />)
          ) : (
            <Empty text="No doses are scheduled for today. Add a schedule to see upcoming doses here." />
          )}
        </article>
      </section>
      <section className="grid-two lower">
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
        <article className="card safety-callout">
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
      </section>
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

const blankMed = {
  name: "",
  generic_name: "",
  strength: "",
  dosage_form: "Tablet",
  route: "Oral",
  dose_quantity: 1,
  dose_unit: "tablet",
  frequency: "",
  instructions: "",
  start_date: new Date().toISOString().slice(0, 10),
  end_date: "",
  status: "active",
  prescriber: "",
  low_stock_threshold: "",
};
function Medications() {
  const qc = useQueryClient(),
    [status, setStatus] = useState(""),
    [search, setSearch] = useState(""),
    [editing, setEditing] = useState<Any | null>(null);
  const meds = q(
    "medications",
    `/api/medications?${new URLSearchParams(status ? { status } : {}).toString()}`,
  );
  const setMedicationStatus = useMutation({
    mutationFn: ({ medicine, next }: { medicine: Any; next: string }) =>
      api(`/api/medications/${medicine.id}`, {
        method: "PUT",
        body: JSON.stringify({ ...medicine, status: next }),
      }),
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ["medications"] });
      qc.invalidateQueries({ queryKey: ["dashboard"] });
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
        <button className="primary" onClick={() => setEditing({ ...blankMed })}>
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
          close={() => setEditing(null)}
          saved={() => {
            setEditing(null);
            qc.invalidateQueries({ queryKey: ["medications"] });
            qc.invalidateQueries({ queryKey: ["dashboard"] });
          }}
        />
      )}
    </>
  );
}
function MedicationModal({
  value,
  close,
  saved,
}: {
  value: Any;
  close: () => void;
  saved: () => void;
}) {
  const [form, setForm] = useState(value);
  const { show, message } = useToast();
  const mutation = useMutation({
    mutationFn: () =>
      api(form.id ? `/api/medications/${form.id}` : "/api/medications", {
        method: form.id ? "PUT" : "POST",
        body: JSON.stringify({
          ...form,
          end_date: form.end_date || null,
          low_stock_threshold:
            form.low_stock_threshold === ""
              ? null
              : Number(form.low_stock_threshold),
        }),
      }),
    onSuccess: saved,
    onError: (e: any) => show(e.message),
  });
  const input = (key: string, label: string, type = "text") => (
    <label>
      {label}
      <input
        type={type}
        required={["name", "strength"].includes(key)}
        value={form[key] ?? ""}
        onChange={(e) =>
          setForm({
            ...form,
            [key]: type === "number" ? Number(e.target.value) : e.target.value,
          })
        }
      />
    </label>
  );
  return (
    <div className="modal-back">
      <section className="modal">
        <div className="card-title">
          <h2>{form.id ? "Edit medicine" : "Add medicine"}</h2>
          <button onClick={close}>
            <X />
          </button>
        </div>
        <p className="muted">
          Historical records are retained. Set a status instead of deleting a
          medicine.
        </p>
        <form
          className="form-grid"
          onSubmit={(e) => {
            e.preventDefault();
            mutation.mutate();
          }}
        >
          {input("name", "Medicine name")}
          {input("generic_name", "Generic name")}
          {input("strength", "Strength")}
          {input("dose_quantity", "Dose quantity", "number")}
          <label>
            Dosage form
            <select
              value={form.dosage_form}
              onChange={(e) =>
                setForm({ ...form, dosage_form: e.target.value })
              }
            >
              <option>Tablet</option>
              <option>Capsule</option>
              <option>Liquid</option>
              <option>Injection</option>
              <option>Other</option>
            </select>
          </label>
          {input("dose_unit", "Dose unit")}
          <label>
            Route
            <select
              value={form.route}
              onChange={(e) => setForm({ ...form, route: e.target.value })}
            >
              <option>Oral</option>
              <option>Topical</option>
              <option>Inhaled</option>
              <option>Injection</option>
              <option>Other</option>
            </select>
          </label>
          {input("frequency", "Frequency")}
          {input("start_date", "Start date", "date")}
          {input("end_date", "End date", "date")}
          <label>
            Status
            <select
              value={form.status}
              onChange={(e) => setForm({ ...form, status: e.target.value })}
            >
              <option>active</option>
              <option>paused</option>
              <option>completed</option>
              <option>discontinued</option>
            </select>
          </label>
          {input("low_stock_threshold", "Low-stock threshold", "number")}
          <label className="full">
            Instructions
            <textarea
              value={form.instructions}
              onChange={(e) =>
                setForm({ ...form, instructions: e.target.value })
              }
            />
          </label>
          <label className="full">
            Prescribing information
            <input
              value={form.prescriber}
              onChange={(e) => setForm({ ...form, prescriber: e.target.value })}
            />
          </label>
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

function Schedule() {
  const qc = useQueryClient();
  const d = q("doses", "/api/doses");
  const setStatus = useMutation({
    mutationFn: ({ id, status }: { id: number; status: string }) =>
      api(`/api/doses/${id}/status`, {
        method: "POST",
        body: JSON.stringify({ status }),
      }),
    onSuccess: () => {
      qc.invalidateQueries();
      qc.invalidateQueries({ queryKey: ["dashboard"] });
    },
  });
  return (
    <>
      <PageHead
        title="Today’s schedule"
        description="Mark each dose as taken, skipped or missed. Taken doses are deducted from your stock."
      />
      {d.isLoading ? (
        <Loading />
      ) : d.isError ? (
        <ErrorBox error={d.error} retry={d.refetch} />
      ) : (
        <section className="card timeline">
          {d.data.length ? (
            d.data.map((e: Any) => (
              <DoseRow
                key={e.id}
                event={e}
                onAction={(id, status) => setStatus.mutate({ id, status })}
              />
            ))
          ) : (
            <Empty text="No doses are scheduled for today." />
          )}
          {setStatus.isError && <ErrorBox error={setStatus.error} />}
        </section>
      )}
      <ScheduleBuilder />
      <ScheduleManager />
    </>
  );
}
function ScheduleBuilder() {
  const qc = useQueryClient();
  const meds = q("medications", "/api/medications?status=active");
  const [f, setF] = useState({
    medication_id: "",
    recurrence: "daily",
    local_time: "08:00",
    start_date: new Date().toISOString().slice(0, 10),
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
      qc.invalidateQueries();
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
              <label className="full">
                Medicine
                <select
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
              </label>
              <label>
                Repeat
                <select
                  value={f.recurrence}
                  onChange={(e) => setF({ ...f, recurrence: e.target.value })}
                >
                  <option value="daily">Every day</option>
                  <option value="weekdays">Selected weekdays</option>
                  <option value="one_time">One time</option>
                </select>
              </label>
              <label>
                Scheduled time
                <input
                  type="time"
                  value={f.local_time}
                  onChange={(e) => setF({ ...f, local_time: e.target.value })}
                />
              </label>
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
              <label>
                Start date
                <input
                  type="date"
                  value={f.start_date}
                  onChange={(e) => setF({ ...f, start_date: e.target.value })}
                />
              </label>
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
      qc.invalidateQueries();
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
    quantity: 1,
    transaction_type: "addition",
    unit: medicine.dose_unit,
    note: "",
  });
  const m = useMutation({
    mutationFn: () =>
      api(`/api/medications/${medicine.id}/stock`, {
        method: "POST",
        body: JSON.stringify(form),
      }),
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ["stock" + medicine.id] });
      qc.invalidateQueries({ queryKey: ["stockmodal" + medicine.id] });
      qc.invalidateQueries({ queryKey: ["dashboard"] });
      setForm({ ...form, quantity: 1, note: "" });
    },
  });
  return (
    <div className="modal-back">
      <section className="modal">
        <div className="card-title">
          <h2>{medicine.name} stock</h2>
          <button onClick={close}>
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
              min={form.transaction_type === "inventory_count" ? "0" : undefined}
              step="any"
              value={form.quantity}
              onChange={(e) =>
                setForm({ ...form, quantity: Number(e.target.value) })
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
const reviewCandidate = (item: Any) => ({
  ...blankPrescriptionItem(),
  ...item,
  schedule_times_text: (item.timing || "").match(/\b(?:[01]\d|2[0-3]):[0-5]\d\b/g)?.join(", ") || "",
});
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
      qc.invalidateQueries({ queryKey: ["prescriptions"] });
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
            const times = schedule_times_text.trim() ? schedule_times_text.split(",").map((value: string) => value.trim()) : [];
            return {
              ...item,
              dosage_form: reviewedChoice(item, "dosage_form"),
              dose_unit: reviewedChoice(item, "dose_unit"),
              route: reviewedChoice(item, "route"),
              frequency: reviewedChoice(item, "frequency"),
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
      qc.invalidateQueries({ queryKey: ["medications"] });
      qc.invalidateQueries({ queryKey: ["dashboard"] });
      qc.invalidateQueries({ queryKey: ["prescriptions"] });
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
  const valid =
    review?.items?.length &&
    review.items.every(
      (x: Any) =>
        x.name.trim() && x.strength.trim() && reviewedChoice(x, "dose_unit") && !/^\d+(?:\.\d+)?$/.test(reviewedChoice(x, "dose_unit")) && !/^(?:daily|once daily|twice daily|three times daily|weekly)$/.test(reviewedChoice(x, "dosage_form").toLowerCase()) && x.start_date && Number(x.dose_quantity) > 0 &&
        (!x.schedule_times_text.trim() || (x.recurrence && x.schedule_times_text.split(",").every((time: string) => /^([01]\d|2[0-3]):[0-5]\d$/.test(time.trim())))) &&
        (!x.recurrence || x.schedule_times_text.trim()) &&
        (!(medicines.data || []).some((m: Any) => m.name.toLowerCase() === x.name.toLowerCase() && m.strength === x.strength) || x.duplicate_action),
    );
  const field = (
    item: Any,
    index: number,
    key: string,
    label: string,
    type = "text",
  ) => (
    <label>
      {label}
      <input
        type={type}
        required={["name", "strength", "dose_quantity"].includes(key)}
        min={key === "dose_quantity" ? "0.001" : undefined}
        step={key === "dose_quantity" ? "any" : undefined}
        value={item[key] ?? ""}
        onChange={(e) =>
          update(
            index,
            key,
            type === "number" ? Number(e.target.value) : e.target.value,
          )
        }
      />
    </label>
  );
  const choiceField = (item: Any, index: number, key: string, label: string, options: string[]) => {
    const current = String(item[key] || "");
    return <label>{label}
      <select value={current} onChange={(e) => update(index, key, e.target.value)}>
        <option value="">Not specified</option>
        {options.map((option) => <option key={option} value={option}>{option}</option>)}
        {current && current !== "__other" && !options.includes(current) && <option value={current}>As scanned: {current}</option>}
        <option value="__other">Other (type below)</option>
      </select>
      {current === "__other" && <input aria-label={`${label} other value`} value={item[`${key}_other`] || ""} onChange={(e) => update(index, `${key}_other`, e.target.value)} placeholder="Enter exactly as written" />}
    </label>;
  };
  const scheduleTimes = (item: Any) => item.schedule_times_text ? String(item.schedule_times_text).split(",").map((value) => value.trim()) : [];
  const setScheduleTime = (item: Any, index: number, timeIndex: number, value: string) => {
    const times = scheduleTimes(item);
    times[timeIndex] = value;
    update(index, "schedule_times_text", times.join(", "));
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
          {file && (
            <img
              className="preview"
              src={URL.createObjectURL(file)}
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
                Required fields must be checked against the prescription before
                confirmation.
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
                  {field(item, index, "name", "Medicine name (as printed)")}
                  {field(item, index, "generic_name", "Generic name (optional, only if printed)")}
                  {field(item, index, "strength", "Strength (for example, 500 mg)")}
                  {field(
                    item,
                    index,
                    "dose_quantity",
                    "Amount per dose (greater than zero)",
                    "number",
                  )}
                  {choiceField(item, index, "dosage_form", "Medicine form (choose what is written)", ["Tablet", "Capsule", "Syrup", "Liquid", "Injection", "Cream", "Ointment", "Drops", "Inhaler", "Patch"])}
                  {choiceField(item, index, "dose_unit", "Dose unit (choose the unit for each dose)", ["tablet", "capsule", "mL", "mg", "g", "drop", "puff", "patch", "application"])}
                  {choiceField(item, index, "route", "How it is taken (only if known)", ["Oral", "Topical", "Inhaled", "Nasal", "Eye", "Ear", "Injection"])}
                  {choiceField(item, index, "frequency", "How often (as written)", ["daily", "Once daily", "Twice daily", "Three times daily", "Weekly", "Selected weekdays", "As needed", "One time"])}
                  <label>Schedule pattern (only if the timing is clear)
                    <select value={item.recurrence || ""} onChange={(e) => update(index, "recurrence", e.target.value)}>
                      <option value="">No schedule yet</option><option value="daily">Every day</option><option value="weekdays">Selected weekdays</option><option value="one_time">One time</option>
                    </select>
                  </label>
                  {(item.recurrence || item.schedule_times_text?.trim()) && <div>
                    <label>Confirmed dose time(s) (use the exact clock time)</label>
                    {(scheduleTimes(item).length ? scheduleTimes(item) : [""]).map((doseTime: string, timeIndex: number) => <div key={timeIndex}>
                      <label>Dose {timeIndex + 1} time
                        <input type="time" value={doseTime} onChange={(e) => setScheduleTime(item, index, timeIndex, e.target.value)} />
                      </label>
                      {scheduleTimes(item).length > 0 && <button type="button" onClick={() => update(index, "schedule_times_text", scheduleTimes(item).filter((_: string, i: number) => i !== timeIndex).join(", "))}>Remove time</button>}
                    </div>)}
                    {scheduleTimes(item).length < 8 && <button type="button" onClick={() => update(index, "schedule_times_text", [...scheduleTimes(item), ""].join(", "))}>Add another time</button>}
                  </div>}
                  {item.schedule_times_text?.trim() && !item.recurrence && <p className="fine">Choose a schedule pattern for these times, or clear the times to save without a schedule.</p>}
                  {item.recurrence && !item.schedule_times_text?.trim() && <p className="fine">Choose at least one exact dose time, or select No schedule yet.</p>}
                  {Number(item.dose_quantity) <= 0 && <p className="fine">Dose quantity must be greater than zero.</p>}
                  {/^(?:daily|once daily|twice daily|three times daily|weekly)$/.test(reviewedChoice(item, "dosage_form").toLowerCase()) && <p className="fine">Choose the medicine form here. “Daily” belongs under How often.</p>}
                  {/^\d+(?:\.\d+)?$/.test(reviewedChoice(item, "dose_unit")) && <p className="fine">Choose a dose unit such as tablet, capsule, or mL. A number belongs under Amount per dose.</p>}
                  {item.recurrence === "weekdays" && <fieldset>
                    <legend>Choose the scheduled weekdays</legend>
                    {["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"].map((day, dayIndex) => <label className="check" key={day}>
                      <input type="checkbox" checked={(item.weekdays || []).includes(dayIndex)} onChange={(e) => update(index, "weekdays", e.target.checked ? [...(item.weekdays || []), dayIndex].sort() : (item.weekdays || []).filter((value: number) => value !== dayIndex))} />{day}
                    </label>)}
                  </fieldset>}
                  {field(item, index, "timing", "Timing on prescription (optional)")}
                  {field(item, index, "duration", "Duration on prescription (optional)")}
                  {item.source_text && <p className="fine">Source text: {item.source_text}</p>}
                  {(medicines.data || []).some((m: Any) => m.name.toLowerCase() === item.name.toLowerCase() && m.strength === item.strength) && <label>Existing medicine found
                    <select value={item.duplicate_action || ""} onChange={(e) => update(index, "duplicate_action", e.target.value)}>
                      <option value="">Choose an action</option><option value="update">Update existing medicine</option><option value="create">Keep a separate medicine</option>
                    </select>
                  </label>}
                  {item.duplicate_action === "update" && (medicines.data || []).filter((m: Any) => m.name.toLowerCase() === item.name.toLowerCase() && m.strength === item.strength).length > 1 && <label>Medicine record to update
                    <select value={item.existing_medication_id || ""} onChange={(e) => update(index, "existing_medication_id", Number(e.target.value))}>
                      <option value="">Choose record</option>
                      {(medicines.data || []).filter((m: Any) => m.name.toLowerCase() === item.name.toLowerCase() && m.strength === item.strength).map((m: Any) => <option value={m.id} key={m.id}>{m.name} · {m.strength} · #{m.id}</option>)}
                    </select>
                  </label>}
                  <label>
                    Start date (confirm before saving)
                    <input
                      type="date"
                      value={item.start_date}
                      onChange={(e) =>
                        update(index, "start_date", e.target.value)
                      }
                    />
                  </label>
                  <label>
                    End date (only if known)
                    <input
                      type="date"
                      value={item.end_date || ""}
                      onChange={(e) =>
                        update(index, "end_date", e.target.value || null)
                      }
                    />
                  </label>
                  <label className="full">
                    Other instructions (as written)
                    <textarea
                      value={item.instructions}
                      onChange={(e) =>
                        update(index, "instructions", e.target.value)
                      }
                    />
                  </label>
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
            <button
              key={c.id}
              className={active === c.id ? "active" : ""}
              onClick={() => setActive(c.id)}
            >
              {c.title}
            </button>
          ))}
        </aside>
        <section className="chat-card">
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
    profile = q("profile", "/api/profile"),
    allergies = q("allergies", "/api/allergies"),
    conditions = q("conditions", "/api/conditions");
  const [name, setName] = useState(""),
    [reaction, setReaction] = useState(""),
    [condition, setCondition] = useState("");
  const save = useMutation({
    mutationFn: (x: Any) =>
      api("/api/profile", { method: "PUT", body: JSON.stringify(x) }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["profile"] }),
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
      qc.invalidateQueries({ queryKey: ["allergies"] });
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
      qc.invalidateQueries({ queryKey: ["conditions"] });
    },
  });
  const updateNamedRecord = (kind: "allergies" | "conditions", id: number, recordName: string, detail: string) =>
    api(`/api/${kind}/${id}`, { method: "PUT", body: JSON.stringify({ name: recordName, ...(kind === "allergies" ? { reaction: detail } : { notes: detail }) }) })
      .then(() => qc.invalidateQueries());
  if (profile.isLoading) return <Loading />;
  if (profile.isError)
    return <ErrorBox error={profile.error} retry={profile.refetch} />;
  const p = profile.data;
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
              save.mutate(p);
            }}
          >
            <label className="full">
              Full name
              <input
                value={p.full_name}
                onChange={(e) => {
                  p.full_name = e.target.value;
                  qc.setQueryData(["profile", "/api/profile"], { ...p });
                }}
              />
            </label>
            <label>
              Date of birth
              <input
                type="date"
                value={p.date_of_birth || ""}
                onChange={(e) => {
                  p.date_of_birth = e.target.value || null;
                  qc.setQueryData(["profile", "/api/profile"], { ...p });
                }}
              />
            </label>
            <label>
              Time zone
              <select
                value={p.timezone}
                onChange={(e) => {
                  p.timezone = e.target.value;
                  qc.setQueryData(["profile", "/api/profile"], { ...p });
                }}
              >
                {timezones(p.timezone).map((z) => (
                  <option key={z} value={z}>{z.replace(/_/g, " ")}</option>
                ))}
              </select>
            </label>
            <div className="save-row full">
              <button className="primary" disabled={save.isPending}>
                Save profile
              </button>
              {save.isSuccess && !save.isPending && <span className="saved"><Check size={16} /> Profile saved.</span>}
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
                placeholder="Allergy name"
                value={name}
                onChange={(e) => setName(e.target.value)}
              />
              <input
                placeholder="Reaction (optional)"
                value={reaction}
                onChange={(e) => setReaction(e.target.value)}
              />
              <button className="primary">Add</button>
            </div>
          }
          error={addAllergy.isError ? addAllergy.error.message : ""}
          onDelete={(id) =>
            api("/api/allergies/" + id, { method: "DELETE" }).then(() =>
              qc.invalidateQueries(),
            )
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
                placeholder="Condition name"
                value={condition}
                onChange={(e) => setCondition(e.target.value)}
              />
              <button className="primary">Add</button>
            </div>
          }
          error={addCondition.isError ? addCondition.error.message : ""}
          onDelete={(id) =>
            api("/api/conditions/" + id, { method: "DELETE" }).then(() =>
              qc.invalidateQueries(),
            )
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
function SettingsPage() {
  const qc = useQueryClient(),
    consent = q("consent", "/api/consent");
  const [categories, setCategories] = useState<string[]>([]);
  useEffect(() => {
    if (consent.data)
      setCategories((consent.data.categories || "").split(",").filter(Boolean));
  }, [consent.data]);
  const save = useMutation({
    mutationFn: () =>
      api("/api/consent", {
        method: "PUT",
        body: JSON.stringify({
          personal_context: consent.data?.personal_context,
          categories,
        }),
      }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["consent"] }),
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
        description="Decide what personal information the AI assistant may use."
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
              checked={!!consent.data?.personal_context}
              onChange={(e) => {
                qc.setQueryData(["consent", "/api/consent"], {
                  ...consent.data,
                  personal_context: e.target.checked,
                });
              }}
            />
            <span /> Let the assistant use my information
          </label>
          <div className={"consent-list" + (consent.data?.personal_context ? "" : " off")}>
            <p className="fine">
              {consent.data?.personal_context
                ? "Choose what the assistant may use:"
                : "Turn on the switch above to choose what the assistant may use."}
            </p>
            {CONSENT_CATEGORIES.map(([c, label, hint]) => (
              <label className="check" key={c}>
                <input
                  type="checkbox"
                  aria-label={label}
                  disabled={!consent.data?.personal_context}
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
    onError: (error) =>
      window.dispatchEvent(
        new CustomEvent("mutation-error", { detail: error.message }),
      ),
    onSuccess: () => {
      void client.invalidateQueries();
    },
  }),
  defaultOptions: {
    queries: { staleTime: 10_000, refetchOnWindowFocus: false },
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
