# MediMate

> A private medication manager for the browser: track medicines and daily doses, get reminders, keep a running stock count, scan prescriptions with AI review, and ask a consent-gated AI assistant about your own plan.

MediMate helps anyone taking one or several medicines keep a single accurate record of what they take, when, and how much stock they have left. Prescriptions can be photographed and transcribed by Google Gemini for human review before saving, and personal records reach the AI only for categories the user explicitly enables. It installs to a phone's home screen as a web app (PWA) with push notifications.

Looking for the offline Android app? See the separate Flutter project, MediMate Mobile.

![React 18](https://img.shields.io/badge/React-18-61DAFB?logo=react&logoColor=white)
![TypeScript](https://img.shields.io/badge/TypeScript-5-3178C6?logo=typescript&logoColor=white)
![FastAPI](https://img.shields.io/badge/FastAPI-0.115+-009688?logo=fastapi&logoColor=white)
![SQLAlchemy](https://img.shields.io/badge/SQLAlchemy-2-D71F00)
![PWA Web Push](https://img.shields.io/badge/PWA-Web%20Push-0F8B8D)
![Google Gemini](https://img.shields.io/badge/AI-Google%20Gemini-4285F4?logo=google&logoColor=white)

![MediMate dashboard](docs/screenshots/dashboard.png)

> [!IMPORTANT]
> MediMate is not a medical device. It does not diagnose, prescribe, or check drug interactions, and it does not replace a doctor or pharmacist.

## Contents

- [Features](#features)
- [Screenshots](#screenshots)
- [Quick start](#quick-start)
- [Notifications](#notifications)
- [Configuration](#configuration)
- [How it works](#how-it-works)
- [API overview](#api-overview)
- [Testing](#testing)
- [Docker deployment](#docker-deployment)
- [Project structure](#project-structure)
- [Security notes](#security-notes)
- [Limitations](#limitations)
- [Troubleshooting](#troubleshooting)
- [Contributing](#contributing)
- [License](#license)

## Features

### Core

| Feature | What it does |
| --- | --- |
| **Medicines** | Add, edit, search and filter medicines (name, generic name, strength, form, route, dose, instructions, dates, prescriber). Medicines can be paused, completed, discontinued or reactivated; history is kept. |
| **Daily schedule** | Daily, selected-weekday or one-time dose times. Dose events are generated in the profile's time zone, including daylight-saving edge cases. Each dose is marked **Taken**, **Skipped** or **Missed**, and can be corrected later. |
| **Dose status** | Unconfirmed doses become *Overdue* at their scheduled time and *Missed* after a grace period (`MISSED_DOSE_GRACE_MINUTES`, default 120). These labels mean "not confirmed in the app", not "not taken". |
| **Notifications** | Web Push (VAPID) with **Mark Taken** / **Skip** actions: due (0–30 min lead), overdue, missed, low-stock and quiet-hours controls. |
| **Stock tracking** | Per-medicine stock record with additions, signed adjustments and inventory counts. Marking a dose *Taken* deducts it; changing it back reverses the deduction. Low-stock alerts use a per-medicine threshold. |
| **Prescription scan** | Upload a JPG/PNG prescription. Gemini transcribes candidate medicines; the user reviews, corrects, chooses dose times, and confirms. Confirmation creates medicines and schedules in a single transaction and cannot be repeated. |
| **Dashboard** | Today's doses, progress, items needing attention, low-stock alerts, and PWA app badge sync. |

### Additional

| Feature | What it does |
| --- | --- |
| **AI assistant** | Chat with saved conversation history. Common questions about your own records ("What medicines am I taking?", "What's next?", "Am I running low?") are answered directly from the database (no Gemini needed) once the matching consent category is on. Other questions go to Gemini with only the consented context. |
| **Consent settings** | Per-category opt-in (profile, medicines, schedule, dose history, allergies, conditions, stock, documents). Personal context is off for new accounts. |
| **Safety centre** | Flags medicines whose name matches a recorded allergy, and active medicines sharing a generic name. Looks up official FDA label excerpts via openFDA, with a DailyMed link. |
| **Profile** | Name, date of birth, time zone, allergies and medical conditions. |
| **Knowledge base** | Upload personal `.txt`/`.md` notes that the assistant can quote (when consented), labelled as unverified. |
| **Demo account** | With `DEMO_MODE=true`, a sample account ("Maya Rao") is created on startup and opened with **Try the demo account** on the login page. |

## Screenshots

| Today's schedule | Prescription scan |
| --- | --- |
| ![Schedule](docs/screenshots/schedule.png) | ![Prescription scan](docs/screenshots/prescription-scan.png) |
| **AI assistant** | **Safety centre** |
| ![Assistant](docs/screenshots/assistant.png) | ![Safety centre](docs/screenshots/safety.png) |

<details>
<summary>More screenshots</summary>

| Medicines | Login | Mobile |
| --- | --- | --- |
| ![Medicines](docs/screenshots/medicines.png) | ![Login](docs/screenshots/login.png) | <img src="docs/screenshots/mobile-dashboard.png" width="240" alt="Mobile dashboard"> |

</details>

## Quick start

### Requirements

| Tool | Version | Notes |
| --- | --- | --- |
| Python | 3.11 or newer | Verified with 3.11 (Windows) and 3.12 (Docker) |
| Node.js + npm | 20 or newer | Verified with Node 24 |
| Gemini API key | optional | Needed only for prescription scanning and free-form AI answers. Create one at [Google AI Studio](https://aistudio.google.com/apikey). |
| Google Chrome | optional | Needed only for the browser tests |

### 1. Clone

```bash
git clone https://github.com/dharani25007-code/MediMate.git
cd MediMate
```

### 2. Configure

Copy `backend/.env.example` to `backend/.env` (the Windows `run-local.ps1` script does this automatically with a generated `JWT_SECRET` if `backend/.env` does not exist yet):

```bash
cp backend/.env.example backend/.env
```

Open `backend/.env` and set at least:

- `JWT_SECRET`: any long random string (for example the output of `openssl rand -hex 32`).
- `GEMINI_API_KEY`: your key, if you want prescription scanning and the AI assistant.

All other defaults work for local use. See [Configuration](#configuration).

### 3. Run

**Windows (PowerShell):**

```powershell
.\run-local.ps1
```

**Linux / macOS (Bash):**

```bash
./run-local.sh
```

Both scripts create `.venv/`, install backend dependencies, build the React frontend (`frontend/dist/`), and start FastAPI on **http://127.0.0.1:8000**. Create an account, or click **Try the demo account**.

The SQLite database is created at `backend/data/medimate.db`, auto-generated Web Push VAPID keys at `backend/data/vapid.json`, and uploaded images in `backend/uploads/`. All runtime artifacts and `.env` files are git-ignored.

<details>
<summary>Development mode (hot reload)</summary>

Run the API and the Vite dev server separately:

```bash
python -m venv .venv
# Linux/macOS: .venv/bin/pip install -r backend/requirements.txt
# Windows:     .\.venv\Scripts\python.exe -m pip install -r backend\requirements.txt
cd frontend && npm install && cd ..

# Terminal 1: API on http://127.0.0.1:8000
cd backend && ../.venv/bin/uvicorn app.main:app --reload

# Terminal 2: frontend on http://localhost:5174
cd frontend && npm run dev
```

Open **http://localhost:5174**. The dev frontend calls the API at `http://localhost:8000` (override with `VITE_API_URL`), and `CORS_ORIGINS` in `backend/.env.example` already allows ports 5173 and 5174.

</details>

## Notifications

Configure them in **Settings → Phone & smartwatch alerts**:

- Phone browsers require **HTTPS** for push subscriptions (`http://localhost` works on the same PC).
- **Android**: open MediMate in Chrome, tap **Install Web App**, then **Enable on this device**.
- **iPhone**: open in Safari, tap **Share → Add to Home Screen**, open MediMate from that icon, then **Enable on this device**.
- Reminders are sent by the server, so it has to be running when a dose is due.

## Configuration

The backend reads `backend/.env` (falling back to `.env` in the repository root). Real environment variables always take precedence.

| Variable | Required | Default | Description |
| --- | --- | --- | --- |
| `JWT_SECRET` | **Yes** | development placeholder | Key used to sign login sessions and notification action tokens. Always set a long random value. |
| `GEMINI_API_KEY` | No | empty | Enables prescription extraction and free-form assistant answers. Without it, those features return a clear "not configured" message. |
| `GEMINI_MODEL` | No | `gemini-3.5-flash` | Gemini model name. |
| `DATABASE_URL` | No | `sqlite:///./data/medimate.db` | SQLAlchemy URL. Relative SQLite paths resolve inside `backend/`. PostgreSQL: `postgresql+psycopg://user:password@host:5432/medimate`. |
| `DEMO_MODE` | No | `true` | Creates the sample "Maya Rao" demo account on startup and enables demo login. |
| `CORS_ORIGINS` | No | `http://localhost:5174` | Comma-separated origins allowed to call the API when served from a separate origin. |
| `UPLOAD_DIR` | No | `backend/uploads` | Where prescription images are stored. |
| `MISSED_DOSE_GRACE_MINUTES` | No | `120` | Minutes after the scheduled time before an unconfirmed dose is labelled *Missed*. |
| `COOKIE_SECURE` | No | `false` | Set to `true` when serving over HTTPS. |
| `VAPID_PUBLIC_KEY` | No | auto-generated | Base64url P-256 public key for Web Push (`backend/data/vapid.json` generated automatically if blank). |
| `VAPID_PRIVATE_KEY` | No | auto-generated | Base64url P-256 private key for Web Push. |
| `VAPID_SUBJECT` | No | `mailto:admin@medimate.local` | VAPID contact URI (`mailto:` or `https://`). |
| `REMINDER_POLL_SECONDS` | No | `30` | Background reminder dispatcher interval (minimum 10 seconds). |
| `VITE_API_URL` | No | `http://localhost:8000` in dev, same origin in builds | Frontend build-time API base URL. |

## How it works

### Architecture

```mermaid
flowchart LR
    Browser["Phone / Desktop Browser<br/>React PWA + sw.js"] -->|"JSON over /api<br/>(session cookie)"| API["FastAPI app<br/>backend/app/main.py"]
    API --> DB[("SQLite (local)<br/>or PostgreSQL")]
    API --> Files[["Upload folder<br/>prescription images"]]
    API -->|"OCR + chat<br/>(server-side key)"| Gemini["Google Gemini API"]
    API -->|"label excerpts"| FDA["openFDA drug label API"]
    API -->|"VAPID Web Push<br/>& ntfy relay"| Watch["Phone & Smartwatch<br/>(Mark Taken / Skip)"]
```

- **Frontend**: a React 18 + TypeScript single-page PWA (`frontend/src/main.tsx`, `frontend/public/sw.js`, `frontend/public/manifest.webmanifest`) built with Vite. TanStack Query manages server state, and Service Worker `BroadcastChannel` updates refresh open tabs immediately when a dose is confirmed from a notification.
- **Backend**: FastAPI (`backend/app/main.py`) with SQLAlchemy 2 models, Pydantic validation, `backend/app/assistant_retrieval.py` for deterministic record answers, and `backend/app/notifications.py` for Web Push / `ntfy` dispatch and signed notification actions.
- **Serving**: when `frontend/dist` exists, FastAPI serves the built PWA (including `/sw.js`, `/manifest.webmanifest`, and icons) from the same origin as `/api`. In Docker, nginx serves `frontend/dist` and proxies `/api` to `api`.
- **AI**: Gemini is called only from the backend. The API key never reaches the browser.

### Prescription scan flow

```mermaid
sequenceDiagram
    actor U as User
    participant W as Web app
    participant A as API
    participant G as Gemini
    U->>W: Choose prescription photo
    W->>A: POST /api/prescriptions/upload
    A->>A: Validate JPG/PNG (≤ 8 MB, ≤ 25 MP), store privately
    U->>W: Extract with Gemini
    W->>A: POST /api/prescriptions/{id}/extract
    A->>G: Image + JSON schema (transcribe legible text only)
    G-->>A: Candidate medicines
    A-->>W: Candidates saved for review (no medicines created)
    U->>W: Review, correct, choose dose times, confirm
    W->>A: POST /api/prescriptions/{id}/confirm
    A->>A: One transaction: medicines + schedules + dose events
```

### Data model

The main tables are `users`, `user_profiles`, `allergies`, `medical_conditions`, `medications`, `medication_schedules`, `dose_events`, `stock_transactions`, `prescriptions`, `prescription_items`, `conversations`, `chat_messages`, `knowledge_documents`, `consent_preferences`, `revoked_sessions`, `notification_preferences`, `push_subscriptions`, and `notification_deliveries`. Every personal table has a `user_id`, and every query is filtered by the signed-in user.

The schema is created automatically on startup. Alembic migrations in `backend/alembic/` are provided for managed databases:

```bash
cd backend && ../.venv/bin/alembic upgrade head
```

## API overview

Interactive OpenAPI docs are served by FastAPI at **http://127.0.0.1:8000/docs** while the server runs. All `/api` routes except register, login, demo, and signed `dose-action` tokens require a session.

| Area | Endpoints |
| --- | --- |
| Health | `GET /health` |
| Auth | `POST /api/auth/register`, `POST /api/auth/login`, `POST /api/auth/demo`, `POST /api/auth/logout`, `POST /api/auth/mobile-session`, `GET /api/auth/me` |
| Profile | `GET/PUT /api/profile`; `GET/POST /api/allergies`, `PUT/DELETE /api/allergies/{id}`; same for `/api/conditions` |
| Medicines | `GET/POST /api/medications`, `GET/PUT /api/medications/{id}` |
| Stock | `GET/POST /api/medications/{id}/stock` |
| Schedules | `GET/POST /api/schedules`, `PUT/DELETE /api/schedules/{id}` |
| Doses | `GET /api/doses?day=YYYY-MM-DD`, `POST /api/doses/{id}/status` |
| Notifications | `GET/PUT /api/notifications/preferences`, `POST /api/notifications/subscriptions`, `POST /api/notifications/unsubscribe`, `DELETE /api/notifications/subscriptions/{id}`, `POST /api/notifications/test`, `GET /api/notifications/history`, `POST /api/notifications/dose-action` |
| Dashboard and safety | `GET /api/dashboard`, `GET /api/safety`, `GET /api/medications/{id}/label-information` |
| Prescriptions | `POST /api/prescriptions/upload`, `POST /api/prescriptions/{id}/extract`, `POST /api/prescriptions/{id}/confirm`, `GET /api/prescriptions`, `GET/DELETE /api/prescriptions/{id}`, `DELETE /api/prescriptions/{id}/image` |
| Assistant | `POST /api/chat`, `GET /api/conversations`, `GET/DELETE /api/conversations/{id}` |
| Consent and documents | `GET/PUT /api/consent`; `GET/POST /api/knowledge`, `DELETE /api/knowledge/{id}` |

## Testing

```bash
# Backend: pytest (55 tests)
# Linux/macOS:
PYTHONPATH=backend .venv/bin/pytest -q backend/tests
# Windows (PowerShell):
$env:PYTHONPATH='backend'; .\.venv\Scripts\python.exe -m pytest -q backend/tests

# Frontend type check + production build
cd frontend && npm run build

# Browser end-to-end tests: 6 Playwright tests (uses your installed Google Chrome)
cd frontend && npm test
```

- **Backend tests** cover authentication and per-account isolation, scheduling and time zones, the dose lifecycle, the stock record, prescription review and confirmation, consent filtering, Gemini error handling with a stubbed provider, and notifications (quiet hours, deduplication, VAPID subscriptions, and signed Taken/Skip actions). Live Gemini is never called.
- **Browser tests** start their own API on port 8099 (database `/tmp/medimate-e2e.db`) and Vite on port 5174, so they never touch your data. Stop any dev server on port 5174 before running them.

## Docker deployment

`docker-compose.yml` runs three services:

| Service | Image | Port | Purpose |
| --- | --- | --- | --- |
| `web` | nginx (built from `frontend/`) | `8080` | Serves the PWA and forwards `/api` to `api` |
| `api` | Python 3.12 (built from `backend/`) | `8000` | FastAPI backend, background notification scheduler, uploads in `uploads` volume |
| `db` | `postgres:16-alpine` | internal | Database in the `postgres` volume, with health check |

```bash
cp .env.example .env     # then set POSTGRES_PASSWORD, JWT_SECRET, and optionally GEMINI_API_KEY / VAPID keys
docker compose up -d --build
```

Open **http://localhost:8080**. Stop with `docker compose down`; add `-v` to also delete the database and uploads.

For a public deployment (required for phone Web Push), put the stack behind HTTPS, set `COOKIE_SECURE=true`, set `DEMO_MODE=false`, pin `VAPID_PUBLIC_KEY` / `VAPID_PRIVATE_KEY` in `.env`, and use a strong `JWT_SECRET`.

### Single-container PaaS deployment (Render, Railway, Fly.io, Cloud Run)

A root [Dockerfile](Dockerfile) is also included for platforms that deploy one web service with automatic HTTPS:

- It builds `frontend/dist` and serves both the PWA and `/api` from FastAPI on `$PORT` (default `8000`).
- Set environment variables on your host: `DATABASE_URL` (PostgreSQL recommended so data persists across deploys), `JWT_SECRET`, `COOKIE_SECURE=true`, `DEMO_MODE=false`, `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT`, and optionally `GEMINI_API_KEY`.
- Keep the web service always-on (non-sleeping) so the background reminder scheduler continues dispatching scheduled doses while no browser tab is open.

## Project structure

```text
MediMate/
├── backend/
│   ├── app/
│   │   ├── main.py                 # FastAPI app: models, auth, demo data, API routes
│   │   ├── notifications.py        # VAPID Web Push, signed dose actions, scheduler
│   │   └── assistant_retrieval.py  # Direct answers from records + document excerpts
│   ├── alembic/                    # Database migrations (0001–0004)
│   ├── tests/                      # pytest suite
│   ├── requirements.txt
│   ├── Dockerfile
│   └── .env.example                # Local configuration template
├── frontend/
│   ├── public/
│   │   ├── manifest.webmanifest    # PWA manifest for Home Screen install
│   │   ├── sw.js                   # Service Worker (push + Taken/Skip notification actions)
│   │   └── *.png                   # App and notification icons
│   ├── src/
│   │   ├── main.tsx                # React app: all pages and components
│   │   └── styles.css
│   ├── e2e/                        # Playwright browser tests
│   ├── nginx.conf                  # Docker web server config
│   ├── Dockerfile
│   └── package.json
├── docs/
│   ├── screenshots/                # Images used in this README
│   └── history/                    # Development reports
├── docker-compose.yml
├── .env.example                    # Docker Compose configuration template
├── run-local.ps1                   # One-command Windows local setup and launch
└── run-local.sh                    # One-command Linux/macOS local setup and launch
```

## Security notes

Implemented:

- **Passwords**: hashed with scrypt and a random salt per user; compared in constant time.
- **Sessions**: HMAC-SHA256 signed tokens with a 12-hour lifetime, stored in an HttpOnly, SameSite=Lax cookie (a bearer header is also accepted). Logout revokes the cookie session.
- **Notification actions**: single-dose **Mark Taken / Skip** callbacks use purpose-scoped HMAC-SHA256 tokens (`JWT_SECRET`) scoped to one user and dose event, verified in constant time.
- **Push privacy**: `sw.js` never caches `/api/*` responses, `ntfy` access tokens are masked in API responses (`has_ntfy_token` only), and expired Web Push subscriptions (`404`/`410`) are pruned automatically.
- **Authorization**: every record lookup is scoped to the signed-in user; other users' records return 404.
- **Input validation**: Pydantic models validate all request bodies.
- **Uploads**: content-type, size and pixel limits; files are checked with Pillow before acceptance and stored outside any public path.
- **AI privacy**: only consented categories are sent to Gemini, and document text is passed as untrusted data.

Not implemented: rate limiting on login, CSRF tokens (SameSite=Lax cookies are the only protection), and account recovery. Review these before exposing the app publicly.

## Limitations

- **Phone Web Push requires HTTPS**: browser Service Worker push subscriptions on mobile devices work over HTTPS (or `http://localhost` on the same computer). Over plain HTTP, use the built-in `ntfy` relay or an HTTPS tunnel.
- **Background reminder process**: scheduled reminders are dispatched by the FastAPI server while it is running.
- **No drug interaction checking**: the safety centre compares names only (allergy names and duplicate generic names).
- **Prescription scanning**: needs a Gemini API key and internet access. It supports JPG/PNG only, not PDF. Output quality depends on image clarity, and responses typically take 15–30 seconds.
- **Single-file UI/API structure**: main routes and React views live primarily in single files.
- **Not production-hardened**: SQLite by default, schema auto-created at startup, and no password reset or email verification.

## Troubleshooting

**"OCR is not configured" or "AI assistant is not configured"**
`GEMINI_API_KEY` is empty. Add it to `backend/.env` and restart the server.

**"The Gemini model '…' is not available"**
Google has retired the configured model. Set `GEMINI_MODEL=gemini-3.5-flash` (or a newer available model) in `backend/.env` and restart.

**Phone notifications don't subscribe over local Wi-Fi HTTP**
Mobile browsers restrict Service Worker push (`PushManager`) to HTTPS origins. Either serve MediMate over HTTPS (e.g. Tailscale Funnel, Cloudflare Tunnel, or a reverse proxy) or enable **ntfy push relay** in **Settings → Phone & smartwatch alerts**.

**Changes to `backend/.env` have no effect**
`run-local.sh` and `run-local.ps1` start the server without auto-reload. Stop it with `Ctrl+C` and start it again.

**The assistant can't see my medicines**
New accounts have personalised answers off. Go to **Settings → Let the assistant use my information**, tick the categories, and click **Save settings**.

**Start again with an empty database**
Stop the server, delete `backend/data/medimate.db` (and `backend/uploads/` contents if desired), then start it again. With `DEMO_MODE=true` a fresh demo account is recreated.

## Contributing

1. Fork the repository and create a branch from `main`.
2. Follow [Quick start](#quick-start) to set up.
3. Make your change and add or update tests.
4. Run the backend tests, `npm run build`, and `npm test` (see [Testing](#testing)).
5. Open a pull request describing the change and how you verified it.

## License & Attribution

No license file is included, so all rights are reserved. Built by [@bharathselvas](https://github.com/bharathselvas) ([development notes](docs/history/README.md)).
