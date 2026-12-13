# MediMate AI Web — Functional and Technical Audit

**Audit date:** 2026-12-09  
**Scope:** Repository inspection and non-destructive verification using new `/tmp` databases, synthetic records, and a synthetic prescription image. No application source, schema, Android files, or existing database records were modified.  
**Evidence labels:** **Confirmed** = observed in source or reproduced; **Suspected** = risk inferred from code but not reproduced; **Unverified** = no adequate runtime evidence.

## 1. Executive summary

This is a real, separate web application: React 18 + TypeScript/Vite, FastAPI/Python, SQLAlchemy, and SQLite locally with an optional PostgreSQL deployment. It has a functioning account model, owner-scoped records, CRUD APIs, dose generation, a stock ledger, review-gated prescription extraction, consent-gated Gemini context, persistent chat records, and an honest safety centre that does not pretend to check drug interactions.

Verified: production frontend build; API startup/health; both Playwright browser workflows; six of seven backend tests (the HTTP integration test stalls); synthetic Gemini OCR upload/extraction/review response; and synthetic personalized Gemini chat with persistence. Browser workflows verify profile/consent and medication → schedule → dose correction → stock. They do **not** cover all screens or the complete requested journey.

The system is suitable for a local demonstration, but not production use as a medication management service. Principal findings are: (1) production security defaults are unsafe (development JWT secret and `Secure=false` cookie); (2) localhost binding in `run-local.sh` prevents another device from reaching the app; (3) reminders are polling notifications only while the app is open; (4) missed doses remain stored as `upcoming` and are merely displayed overdue on the dashboard; (5) safety checks are limited exact-string heuristics and no interactions are checked; (6) the assistant requires Gemini and explicit consent for personal context, sends selected categories as bulk context, and has no verified clinical knowledge retrieval; and (7) prescription uploads and their history have no delete/list user interface or cleanup path.

No browser console page errors occurred in the first end-to-end workflow. A direct desktop/tablet/mobile visual layout review was not performed; CSS includes breakpoints at 900 px and 560 px, but actual rendering at each requested viewport remains unverified.

## 2. Actual stack and repository structure

| Area | Actual implementation |
|---|---|
| Frontend | React 18, TypeScript, Vite 6, React Router 7, TanStack Query 5, Recharts, Lucide icons, CSS/Tailwind directives |
| Backend | Python 3.11+ documented; FastAPI, Pydantic 2, SQLAlchemy 2, Uvicorn |
| Database | SQLite default; PostgreSQL supported via `DATABASE_URL` and compose |
| Database location | Running Uvicorn from `backend/`: `backend/data/medimate.db` by default. `run-local.sh` changes to `backend/` before launch. Relative paths are process-working-directory dependent. |
| API | JSON REST under `/api`; multipart uploads for prescriptions and knowledge documents; same-origin in packaged build, Vite dev server plus API in development |
| State/routing | TanStack Query server cache; React component state; React Router; `localStorage` only stores a session-present marker and notification de-duplication keys; chat composer handoff uses `sessionStorage` |
| AI | Google GenAI Python SDK from FastAPI; default model `gemini-3.5-flash`; server-side `GEMINI_API_KEY`; image-to-JSON extraction and text chat |
| File storage | Prescription originals in private local filesystem `UPLOAD_DIR`; knowledge text stored in DB. Production compose maps uploads to a named volume. |
| Notifications | Browser Notification API, 30-second polling while authenticated app is mounted; no service worker/push backend |
| Config | `.env` loader in backend; `backend/.env.example`, `frontend/.env.example`; Compose variables; frontend `VITE_API_URL` |
| Tests/build | pytest, Playwright, TypeScript build, Vite production build |

Top-level relevant files: `backend/app/main.py` (models, API, business rules, Gemini); `backend/alembic/versions/0001_initial_web_schema.py`; `backend/tests/`; `frontend/src/main.tsx` (screens and client API); `frontend/src/styles.css`; `frontend/e2e/workflows.spec.ts`; `docker-compose.yml`; `run-local.sh`; `README.md`.

### Relationship to Android

The README identifies `../medimate-ai` as a separate Flutter application. This repository has no Flutter source or shared client library. The web schema and APIs are local to this repository; no shared backend/database or synchronization mechanism was found. The Android application was not run or modified. Web changes therefore do not intrinsically introduce Android regressions, and Android can remain independent, but records do not synchronize based on inspected implementation.

### Architecture and data flow

```mermaid
flowchart LR
  U[Browser user] --> R[React / Router screens]
  R --> Q[TanStack Query cache]
  Q -->|fetch JSON / multipart, cookie| F[FastAPI]
  F --> A[Auth, validation, ownership checks]
  A --> S[SQLAlchemy models and business logic]
  S --> D[(SQLite local / PostgreSQL compose)]
  F --> FS[(Private upload directory / volume)]
  F -->|only if configured; context only with consent| G[Gemini API]
  G --> F
  F --> Q
  R --> N[Browser Notification API polling]
  N -->|GET auth + dose events every 30s| F
```

The browser never calls Gemini directly. React calls FastAPI with `credentials: "include"`; FastAPI validates the signed cookie or bearer token, scopes personal record lookups to the authenticated user, accesses SQLAlchemy, and makes provider calls server-side. The API returns results to React Query, which invalidates cached queries after mutations.

## 3. Startup, runtime, environment, deployment

### Exact documented commands

Prerequisites: Python 3.11+ and Node 20+. From repository root:

```bash
cp .env.example backend/.env
python -m venv .venv
. .venv/bin/activate
pip install -r backend/requirements.txt
cd frontend && npm install && cd ..
```

Development, two terminals:

```bash
cd backend && uvicorn app.main:app --reload
```

```bash
cd frontend && npm run dev
```

Open `http://localhost:5174`; API defaults to `http://localhost:8000`. `VITE_API_URL` can override the frontend API origin.

One-command local launch: `./run-local.sh`, then `http://localhost:8000`. It creates `.venv` if absent, runs `pip install`, `npm ci`, builds the frontend, and starts Uvicorn at `127.0.0.1:8000`. It requires dependencies already cached or network access for installs. It is bound to loopback, so other devices cannot reach it.

Checks: `PYTHONPATH=backend pytest -q backend/tests`; `cd frontend && npm run build`; `cd frontend && npm test`. Production option: `docker compose up --build` after providing `POSTGRES_PASSWORD`, `JWT_SECRET`, and appropriate `CORS_ORIGINS`; Gemini key is optional for core CRUD but required for chat/OCR. Compose uses PostgreSQL and upload volume. No deployment was performed.

### Runtime observations

- API launched with a fresh `/tmp` DB and upload directory; `GET /health` returned `{"status":"ok", ... "demo_mode":false}`.
- `npm run build`: passed TypeScript and Vite build. Output JS is 665.34 kB minified (192.77 kB gzip); Vite warns over 500 kB.
- First sandboxed Playwright run could not reach local server health within 60 seconds. Rerun with localhost access succeeded: **2 passed**.
- Frontend requests same-origin API in production when `VITE_API_URL` is unset. Backend serves `frontend/dist` when present. Alternatively compose serves static frontend via Nginx; the Nginx config has SPA fallback but no API proxy, so frontend build-time `VITE_API_URL` must point to a reachable API.
- Internet is needed for package installs and Gemini. The existing environment had dependencies installed; runtime API/core flows ran without provider network, while synthetic Gemini calls succeeded when allowed.
- Public deployment is technically possible with HTTPS reverse proxy, backend, persistent PostgreSQL, and private persistent uploads, but current defaults require security/configuration work. Frontend-only hosting is insufficient: private data and Gemini operations require the API/database.

## 4. Database schema and persistence

Models in `backend/app/main.py`; initial Alembic revision creates metadata. Startup also executes `Base.metadata.create_all`, so fresh local startup initializes tables automatically. Alembic is the documented deployment authority. The initial migration is metadata-driven, not a set of frozen explicit table operations; future changes need careful migration discipline.

```mermaid
erDiagram
  USERS ||--o| USER_PROFILES : owns
  USERS ||--o{ ALLERGIES : owns
  USERS ||--o{ MEDICAL_CONDITIONS : owns
  USERS ||--o{ MEDICATIONS : owns
  MEDICATIONS ||--o{ MEDICATION_SCHEDULES : scheduled
  MEDICATIONS ||--o{ DOSE_EVENTS : tracked
  MEDICATION_SCHEDULES ||--o{ DOSE_EVENTS : generates
  MEDICATIONS ||--o{ STOCK_TRANSACTIONS : ledger
  USERS ||--o{ PRESCRIPTIONS : uploads
  PRESCRIPTIONS ||--o{ PRESCRIPTION_ITEMS : confirms
  USERS ||--o{ CONVERSATIONS : owns
  CONVERSATIONS ||--o{ CHAT_MESSAGES : contains
  USERS ||--o{ KNOWLEDGE_DOCUMENTS : owns
  USERS ||--o{ CONSENT_PREFERENCES : controls
  USERS ||--o{ REVOKED_SESSIONS : revokes
```

| Table | Key fields/relationship | Notes |
|---|---|---|
| `users` | PK id, unique/indexed email, password hash | account root |
| `revoked_sessions` | digest PK, created timestamp | revoked signed-cookie digest |
| `user_profiles` | unique user FK, name, DOB, timezone, demo flag | one profile per user |
| `allergies`, `medical_conditions` | inherited id/user FK/created_at, name, reaction or notes | owned collections |
| `medications` | user FK, name/generic/strength/dose/frequency/instructions/dates/status/threshold | soft lifecycle through status |
| `medication_schedules` | user + medication FKs, recurrence/weekdays/local time/date range/active | recurrence configuration |
| `dose_events` | user + medication + nullable schedule FKs, UTC timestamp/status; unique `(schedule_id, scheduled_at)` | schedule delete sets schedule FK null; medication delete cascades |
| `stock_transactions` | user + medication FKs, signed quantity/type/note | append-style ledger; balance calculated by summation |
| `prescriptions` | user FK, filename/path/status | source file kept on disk |
| `prescription_items` | user + prescription FK, serialized JSON | confirmed extraction snapshots |
| `conversations`, `chat_messages` | user FK; message conversation FK/role/content/sources | messages persist; `sources` is not used as RAG evidence |
| `knowledge_documents` | user FK, title/content/kind/checksum | raw TXT/Markdown text |
| `consent_preferences` | user FK, boolean, comma-separated categories | no unique constraint on user FK; API queries first matching row |

Indexes exist on user ownership columns and commonly queried FK/status/time columns; unique constraints exist on user email, profile user, and schedule/time dose identity. No explicit DB checks constrain status vocabulary/dose quantities; Pydantic validates most API inputs. Transactions are generally committed per endpoint. Dose status and stock ledger changes are committed together, but other multi-step operations use implicit transaction boundaries. SQLite foreign-key enforcement configuration was not explicitly enabled in the SQLite engine. No migration beyond the initial revision found.

Persistence is evidenced by database-backed APIs and e2e workflows within one process. Restart persistence was not directly exercised against a retained test account. The default database file and existing local records were not inspected.

## 5. Screens, routes, APIs, and feature matrix

Screens/routes: `/login`, `/` Dashboard, `/medications`, `/schedule`, `/stock`, `/scan`, `/assistant`, `/safety`, `/knowledge`, `/profile`, `/settings`. Components include auth, shell/navigation, dashboard/stat/dose rows, medicine modal, schedule builder/manager, stock cards/modal, scanner/review, chat/history, safety cards, knowledge upload/list, profile/record lists, settings, loading/error/empty/toast notices.

Backend endpoints (all JSON except indicated upload):

| Method/path | Purpose and notable behavior |
|---|---|
| `GET /health` | readiness/status |
| `POST /api/auth/register`, `/login`, `/demo`, `/logout`; `GET /api/auth/me` | account/session; signed 12-hour cookie; bearer accepted |
| `GET/PUT /api/profile` | profile, IANA timezone validation, re-reconcile schedules |
| `GET/POST/DELETE /api/allergies`, `/api/conditions` | owner-scoped collection create/list/delete; no edit endpoint |
| `GET/POST /api/medications`; `GET/PUT /api/medications/{id}` | medication CRUD except hard delete (UI uses discontinued status); list status/name filters |
| `GET/POST /api/medications/{id}/stock` | computed balance and ledger transaction |
| `GET/POST /api/schedules`; `PUT/DELETE /api/schedules/{id}` | create/edit/stop; DELETE is soft stop |
| `GET /api/doses?day=`; `POST /api/doses/{id}/status` | generated day events and taken/skipped/missed status |
| `GET /api/dashboard`, `/api/safety` | aggregates and explicit limited safety checks |
| `POST /api/prescriptions/upload` (multipart); `POST /api/prescriptions/{id}/extract`; `/confirm` | image validate/store, Gemini extraction, reviewed medication creation |
| `GET/POST/DELETE /api/knowledge[/{id}]` | TXT/Markdown upload, list and delete |
| `GET/PUT /api/consent` | personal-context categories |
| `GET /api/conversations`, `GET/DELETE /api/conversations/{id}` | history, read, delete |
| `POST /api/chat` | Gemini completion; returns conversation/message and context-use boolean |

No separate repositories/services layer: domain models and endpoint logic are concentrated in `backend/app/main.py`. Frontend mutations use REST endpoints; `MutationCache` invalidates all queries on success, causing more refetches than necessary. Request validation mostly uses Pydantic; errors are FastAPI detail messages rather than a single custom envelope. All private API routes use authenticated user dependency, with record ownership checks where IDs are used.

| Feature | Status | Evidence / boundary |
|---|---|---|
| Auth, ownership isolation | **WORKING** | account isolation backend test and browser registration workflows; test HTTP login/logout case stalls |
| Dashboard | **WORKING** | values computed from DB/API; e2e navigation; demo account explicitly synthetic |
| Medication add/edit/status/search/filter | **PARTIALLY WORKING** | CRUD/list and status/search UI; no true delete; no duplicate handling; e2e add verified, edit/search not exercised |
| Allergies/conditions/profile | **PARTIALLY WORKING** | API/UI create/read/delete and profile update; no edit for named records; profile e2e saves; allergy/condition runtime writes not covered by Playwright |
| Schedule and dose tracking | **WORKING** for core lifecycle | recurring/one-time/weekday generation, unique event key, status and correction; e2e verified taken then skipped stock correction |
| Automatic missed status | **PARTIALLY WORKING** | dashboard marks display status overdue only; stored dose remains upcoming |
| Browser reminders | **PARTIALLY WORKING** | real Browser Notification API and polling while page lives; no background/closed delivery |
| Prescription OCR | **WORKING** for synthetic JPG/PNG path | real Gemini returned a candidate and review-required flag; no patient data used; poor handwriting/failure variants untested |
| AI assistant | **WORKING** with provider and consent | actual synthetic contextual request referenced med/allergy and persisted; actual clinical reliability not established |
| Knowledge/RAG | **LEXICAL RETRIEVAL** | uploaded user documents are keyword-ranked and excerpts injected only with consent; no medical corpus or verified citations |
| Safety centre | **PARTIALLY WORKING** as limited heuristics | exact generic duplicate and substring allergy match; explicitly says identity unresolved/interactions unavailable |
| Stock | **WORKING** core ledger | e2e verified deduction and reversal on taken→skipped; negative balance permitted |
| Prescription history/delete | **MISSING** from UI/API | upload/extract/confirm only; no list/delete endpoint or filesystem cleanup |
| Chat delete/history | **PARTIALLY WORKING** | DB and list/read/delete API exist; chat persistence verified, delete UI absent |
| Visual responsive/accessibility | **UNVERIFIED** | responsive breakpoints and labels exist; viewport rendering and accessibility audit not executed |

## 6. Functional findings by area

### Dashboard

Active medicine count, today events, taken/pending/attention counts, low-stock warnings, and event list come from `/api/dashboard` and underlying records. Dashboard query invalidates following successful mutations through broad query-cache invalidation. The greeting uses local browser time; only demo account receives name “Maya”; normal account greeting omits profile name. There are no evident fake dashboard totals. “Needs attention” counts skipped and overdue events together. Stock warnings only exist when user supplies a threshold; missing threshold is not a warning. Dose history beyond today is not displayed here.

### Medication management

Create/update is persisted. Fields include generic name, strength, form, route, quantity/unit, frequency, instructions, dates, status, prescriber and low-stock threshold. Search is client-side over fetched medicines; server also supports name query but frontend does not use it. Status filter is sent to backend. There is no duplicate medication guard. Delete is represented by setting `discontinued`; historical records remain. Paused/completed/discontinued medication status stops future dose generation after schedule reconciliation. No medication archive/reactivation-specific workflow beyond selecting status in edit form.

### Profile and medical records

Profile supports full name, DOB, timezone; future DOB and invalid IANA timezone are rejected. Allergies support name/reaction; conditions name/notes. Named records can be added, listed and deleted but not updated. Profile, allergies and conditions feed personal context only when context is globally enabled and the corresponding category is selected. Runtime testing of CRUD across a real browser refresh/restart was incomplete.

### Schedule, dose lifecycle, dates, timezones

Schedule creation supports one-time, daily, selected weekdays and one local time per schedule; multiple daily doses are represented by multiple schedule rows. Event generation is independent of notification permissions, horizon 45 days, bounded by both schedule and medicine date ranges, and converts profile-local time to UTC. A DB unique constraint on `(schedule_id, scheduled_at)` plus check/insert and nested transaction catches concurrent duplicates. Schedule edit/stop deletes future `upcoming` generated events and preserves non-upcoming history. Schedule DELETE is soft stop. End-date changes via medication edit reconcile future events. Start/end validation exists for schedules/medicines.

Past scheduled events do not transition to `missed`. Dashboard derives `display_status=overdue`; `/api/doses` returns stored `upcoming`, so schedule page labels overdue doses “upcoming” and keeps Taken/Skip/Missed actions. Timezone conversion explicitly documents ambiguous fall-back as earlier occurrence; attaching `ZoneInfo` directly to nonexistent local time does not robustly validate/move-forward across all DST gaps, despite comment wording. User timezone changes re-reconcile future events. Dose event timestamps are UTC, though SQLite may return naive values which code accommodates in dashboard/browser.

Specific Android-problem comparison: permission-dependent generation **not present**; stale future events **handled for schedule/medication changes** by reconciliation; past missed transition **not implemented**; taking without stock **works by design**; dates **bounded and validated**; duplicate prevention **implemented**; timezone handling **mostly explicit, DST edge still suspected**.

### Reminders

Settings requests browser permission on explicit button click. A signed-in mounted shell polls auth + today doses every 30 seconds, checks due events from now back through five minutes, and deduplicates per account/event in localStorage. It uses a browser Notification when available and swallows polling exceptions. This can work in a foreground tab and may be throttled when inactive; it cannot run when app process/browser is closed. No service worker, push subscription, server job, or notification delivery service exists. Schedule edits do not create separate reminder records, so there is no stale backend reminder to cancel. Browser refresh preserves the schedule and localStorage dedupe; app shutdown means no delivery until reopened, and a previously due dose outside five minutes is not announced.

### Prescription OCR

Backend accepts `image/jpeg`/`image/png` MIME, max 8 MB and 25 MP, verifies actual Pillow image format, then stores private file. PDF unsupported. Client shows a local image preview and uploaded filename. Extraction sends actual bytes to configured Gemini with a JSON schema and “do not guess” prompt, catches parse/provider errors, limits returned items, normalizes quantity, and returns warnings/confidence/uncertainty. UI requires review and explicit confirmation; candidate state is transient browser state. Confirmation endpoint validates MedicationIn records and guards repeat confirmation. Synthetic real-provider test: one synthetic PNG uploaded; actual `gemini-3.5-flash` returned one candidate; review_required true; no medication created before confirm. Handwriting, blur, invalid file, rate limit and malformed response branches were source-inspected but not separately provoked. A prescription can be left uploaded indefinitely; no history screen/list/delete/image cleanup found.

### AI assistant and knowledge retrieval

Gemini calls use Google GenAI SDK from backend, model defaults to `gemini-3.5-flash`, 30-second timeout, max output tokens 4096. Missing key returns honest 503. Error handling maps auth/model/quota/provider failures to generic statuses. Prompt forbids diagnosis/prescribing/dose changes, says emergencies need urgent local care, and treats user documents/history as untrusted. API returns generic answer without consent; with consent, selected profile, medicines, allergy, condition, schedule, dose and knowledge categories are serialized into prompt. Profile context is age and timezone, not name/DOB. At most 80 most recently inserted records/category; document excerpts top-three keyword-ranked at 3000 chars. This can be more data than a particular question needs; no per-request confirmation UI, but persistent category consent is explicit and revocable. Actual synthetic test confirmed the selected medicine/allergy appeared in response and chat row persisted.

Conversation rows and both roles persist. Prompt assembly includes only previous **user** messages (assistant messages are omitted), capped at 12 messages; long-lived history is unbounded in storage. Thus continuity is partial. Assistant cannot access stock transactions, so it cannot reliably answer “which medication is running low”; dose event history is capped and not queried by date; schedules and events may be too much or stale for “next dose” claims. The system has no verified medical retrieval corpus, provider citations, output fact-check, or evaluation harness. Ordinary generative output remains capable of hallucination despite prompt safeguards.

Knowledge upload stores user-provided TXT/Markdown (max 2 MB UTF-8) in DB, not a verified medical corpus. Chat optionally tokenizes question into words, ranks docs by count of occurrences in title/content and injects top three excerpts. This is **lexical retrieval** (basic keyword scoring), not semantic/hybrid vector RAG. No chunking, embeddings, vector DB, trusted source ingestion, citations, source attribution, document parser beyond UTF-8 text, or retrieval quality test. UI correctly labels content unverified.

### Medication safety

`/api/safety` checks active meds only. Duplicate grouping lowercases/strips generic name or brand, but does not normalize ingredients/synonyms/strength/form. Allergy check is case-insensitive substring of allergy name within medication name + generic name; it ignores reaction, cross-reactivity, ingredient identity and condition risks. No RxNorm client integration exists; status says unresolved. No interaction source or interaction check exists, and UI explicitly says unavailable. Safety query is read on screen mount/cache invalidation; global mutation invalidation generally refreshes it after changes. A “no exact matches” display is narrowly worded and not called safe. These checks must not be relied on clinically.

### Stock

Balance equals additions/adjustments minus dose deductions. Dose quantity is deducted on transition to taken, including with zero/missing stock, and correction away from taken writes an adjustment to restore ledger balance. Repeated taken does not double-deduct; e2e exercised taken→skipped. Negative stock is allowed and low-stock threshold displays when balance `<=` threshold. Ledger rows carry event ID in note, not dedicated FK; exact note query is used for reversal. Units are free text and may not match transaction quantities. No refill estimate or stock transaction edit/delete UI; no independent transaction history view details beyond stock screen. Stock mutations and dose status share one DB session/commit, so normal commit is atomic at DB transaction level.

## 7. Security, privacy, UX, performance

### Security and privacy

Positive controls: server-only Gemini credentials; password `scrypt`; signed HMAC session cookie, HTTP-only, SameSite=Lax, 12-hour expiry; optional bearer support; owner scoping on personal records; upload type/content/size/pixel checks; filenames sanitized and UUID-prefixed; document size/UTF-8 checks; no direct public static mount of uploads; consent controls AI context categories; generic provider error messages. `.env` values were not printed or copied into this report. Credential presence was checked without revealing value. No repository git metadata could be queried in this workspace view (`git status` reported it is not a repository), so tracked-secret status cannot be verified.

Risks: default `JWT_SECRET` is a known development value and default `COOKIE_SECURE=false`; Compose does not override cookie security. Production must explicitly set strong secret and secure cookie behind HTTPS. No login/register/chat/upload rate limits, email verification, account deletion, data retention/backup policy, audit trail for reads, CSRF token, or session revocation cleanup. CORS permits credentials for configured origin list; production must narrow list. Compose publishes API port 8000 directly; TLS depends on external proxy. Prescription file is sent to Gemini on extract; selected personal context is sent on chat. The user is informed through consent and UI language but no per-question review. Chat output renders through React text nodes (not raw HTML); no obvious XSS sink found. SQLAlchemy expressions are parameterized. Upload content is parsed/verified; archive extraction/path traversal is not used.

### UX/accessibility

Loading, empty and generic error states exist; query errors often have Retry. Mutations have inline/global errors and some success toast/messages. Some add/delete profile operations use `.then` without local error handling and rely on global MutationCache only when mutation-based; direct promise deletes have no catch. Search/filter, forms, status, demo mode and notices are visible. Mobile nav and CSS responsive breakpoints exist. Findings to verify visually: mobile hides chat history list entirely, so conversation selection is unavailable at narrow width; long medication forms/dialog scrolling and wide schedule rows; keyboard focus behavior, contrast, screen-reader announcements for toast/errors, focus trapping/restoration in modals, chart alternative text, and all small viewport overflow. No redesign attempted.

### Performance evidence

Measured production bundle: 665.34 kB minified JS / 192.77 kB gzip; CSS 19.11 kB / 5.19 kB gzip. Build warns JS exceeds 500 kB. E2E pages completed quickly in the local test run, but no formal timing or memory instrumentation was run. Dashboard stock loop issues one ledger query per active medicine; dashboard includes `doses()` and additional per-event medication owner lookups (N+1 patterns). Broad invalidation after every mutation refetches all active query keys. Image upload buffers up to 8 MB in memory; Gemini request latency not benchmarked beyond single synthetic calls.

## 8. End-to-end journey results

| Requested step | Result | Evidence/limitation |
|---|---|---|
| Open website | **Pass** | Playwright opened Vite app and navigated authenticated routes; API health verified |
| Create/update profile | **Pass** | Browser workflow saved DOB and profile; no restart test |
| Add allergy | **Unverified** in browser journey | CRUD source/API exists; e2e does not exercise allergy creation |
| Add condition | **Unverified** in browser journey | CRUD source/API exists; e2e does not exercise condition creation |
| Upload synthetic prescription | **Pass** | Direct API function with isolated DB/upload dir and generated PNG |
| OCR extract | **Pass** | Actual Gemini returned one candidate; model name and candidate contents withheld from report |
| Review and confirm extraction | **Partially verified** | Review-required response and UI confirmation code inspected; provider candidate was not saved through UI, to avoid unnecessary medication mutation even in synthetic DB |
| Create schedule | **Pass** | Playwright created daily schedule |
| View today’s doses | **Pass** | e2e saw generated dose event and action |
| Mark Taken | **Pass** | e2e observed taken state and stock deduction |
| Verify stock changes | **Pass** | e2e saw balance decrease then restore after Skip correction |
| Verify dose history | **Partially pass** | event state and persistence visible in schedule; long-term historical query not tested |
| Ask AI about stored medication | **Pass** | actual synthetic contextual Gemini test referenced synthetic medication |
| Ask AI about stored allergy | **Pass** | same request referenced synthetic allergy |
| Open safety dashboard | **Unverified in browser** | navigation and code inspected; no dedicated safety assertions |
| Edit medication, verify cross-system refresh | **Unverified** | edit code/reconciliation inspected; no browser edit journey |
| Refresh/restart persistence | **Partially verified** | APIs are DB-backed; current e2e processes share DB; no explicit restart assertion |

No failed feature was silently marked passed. Full workflow is **not fully verified**.

## 9. Test/build/runtime results

| Check | Command | Result |
|---|---|---|
| Backend unit/regression/AI tests (excluding HTTP integration) | `PYTHONPATH=backend .venv/bin/pytest -q backend/tests/test_smoke.py backend/tests/test_regressions.py backend/tests/test_ai_and_review.py` with new `/tmp` DB env | **6 passed** in 1.26 s; deprecation warnings for FastAPI `on_event` and Google SDK typing |
| HTTP integration test | `PYTHONPATH=backend timeout 25s .venv/bin/pytest -vv tests/test_http.py` | **Timed out** after collection, stalled at `test_http_account_and_medication_isolation`; no assertion result |
| Full backend suite | `PYTHONPATH=backend timeout 40s .venv/bin/pytest -vv backend/tests` with isolated DB env | **Timed out** in same HTTP test; preceding 3 test cases passed before stall |
| Frontend production build | `cd frontend && npm run build` | **Pass** (`tsc -b`, Vite); large chunk warning above |
| Browser E2E | `cd frontend && npm test` | **2 passed**; routes/profile/consent; medicine/schedule/taken/stock correction |
| API startup | isolated Uvicorn, `/health` | **Pass** |
| Gemini OCR | generated synthetic PNG; actual configured server key/model; temporary DB/upload path | **Pass** extraction and review-required response |
| Gemini contextual chat | synthetic medication/allergy/condition; explicit category consent; ephemeral DB | **Pass** response referenced selected med/allergy; assistant chat persisted |
| Lint/type/static analysis | no dedicated lint script found | **Not run / unavailable** |
| Browser multi-viewport visual check | no screenshot/viewport assertions in tests | **Not run** |

Important coverage gaps: no tests for real interaction correctness, allergy/condition edge matching, DST gaps, stale generated events after all edit combinations, auto-missed behavior, inactive/closed browser reminders, file upload invalid cases, OCR malformed/rate-limited providers, account deletion, prescription file cleanup, knowledge ranking/citations, restart persistence, or production CORS/TLS configuration.

## 10. Issue register

### SEC-001 — HIGH — Development authentication defaults are deployable

- **Feature / status:** session signing / **Confirmed** source risk.
- **Evidence/location:** `backend/app/main.py:47-48`; default secret is a public development string; `COOKIE_SECURE` defaults false. `docker-compose.yml` does not set `COOKIE_SECURE`.
- **Reproduction:** run/deploy without overriding `JWT_SECRET`; signed sessions use that value. Serve over HTTPS with default `COOKIE_SECURE`; cookie lacks Secure flag.
- **Expected / actual:** production should fail closed without a strong secret and issue Secure cookies under HTTPS; current config accepts unsafe defaults.
- **Impact:** session forgery if default secret is used; session cookie exposure risk on HTTP paths.
- **Recommended fix:** require deployment secrets and set secure-cookie policy for production; add startup validation. **Dependency:** before any public deployment.
- **Severity / verification:** HIGH; confirmed by source, not exploited.

### SEC-002 — HIGH — No abuse throttling or account lifecycle protections

- **Feature / status:** auth/API hardening / **Confirmed missing**.
- **Evidence/location:** `backend/app/main.py:284-306`, `/api/chat`, uploads; no rate-limit/auth abuse controls or email verification/account deletion found.
- **Reproduction:** repeated login/register/provider calls are accepted subject to application/provider limits.
- **Expected / actual:** sensitive auth and costly AI/upload endpoints should be bounded; no app-level throttling found.
- **Impact:** brute-force/automated account creation, Gemini cost exhaustion, service abuse; users cannot self-delete all data.
- **Recommended fix:** rate limits, account lifecycle and retention controls before public use. **Dependency:** production security plan.
- **Severity / verification:** HIGH; source-inspected, abuse not load-tested.

### SEC-003 — MEDIUM — Bearer-token logout does not revoke the bearer session

- **Feature / status:** API session revocation / **Confirmed**.
- **Evidence/location:** `backend/app/main.py:300-306`; logout hashes/revokes only `request.cookies["medimate_session"]`, while `current_user` also accepts an Authorization bearer token at lines 205-217.
- **Reproduction:** authenticate an API client with bearer token but no cookie; call logout; reuse bearer token before expiry.
- **Expected / actual:** logout should revoke whichever credential authenticated the request; current code only deletes/revokes cookie value.
- **Impact:** API clients may believe logout ended their session while token remains usable for up to 12 hours.
- **Recommended fix:** revoke the authenticated credential or stop issuing/accepting bearer tokens if unsupported. **Dependency:** session model decision.
- **Severity / verification:** MEDIUM; confirmed by source, not exercised in runtime.

### NET-001 — MEDIUM — One-command launch is laptop-only

- **Feature / status:** network access / **Confirmed**.
- **Evidence/location:** `run-local.sh:8` binds `127.0.0.1`; `README.md` says keep process running.
- **Reproduction:** run `./run-local.sh`; another device cannot connect to loopback-bound host.
- **Expected / actual:** another device access requires LAN bind/firewall and reachable API; current launch only serves the same machine.
- **Impact:** local demo cannot be opened by another device; app stops when dev laptop/server stops.
- **Recommended fix:** document/provision an intentional LAN or hosted deployment with auth/network controls. **Dependency:** desired deployment topology.
- **Severity / verification:** MEDIUM; confirmed from bind address; cross-device network test not performed.

### MED-001 — MEDIUM — Overdue doses never transition to missed

- **Feature / status:** dose state / **Confirmed**.
- **Evidence/location:** `backend/app/main.py:397-408` sets derived `display_status="overdue"`, but does not persist missed; `/api/doses` returns stored `upcoming` at lines 373-378. Schedule screen renders `event.status` (`frontend/src/main.tsx:851-894`).
- **Reproduction:** create a scheduled dose in the past, leave it untouched, fetch `/api/doses` and dashboard.
- **Expected / actual:** past unconfirmed dose should become missed or be clearly overdue consistently; DB remains upcoming and schedule page labels it upcoming while dashboard attention count treats it overdue.
- **Impact:** inaccurate adherence/history and inconsistent screens.
- **Recommended fix:** define a transactional missed/overdue policy and expose same derived status consistently. **Dependency:** agree on grace period and status semantics.
- **Severity / verification:** MEDIUM; logic confirmed, synthetic expired-time workflow not separately executed.

### TIME-001 — MEDIUM — DST nonexistent local times are not explicitly resolved

- **Feature / status:** schedule timezone / **Suspected** edge case.
- **Evidence/location:** `backend/app/main.py:250-253` directly attaches `ZoneInfo` to wall time then converts; code comment claims nonexistent time moves forward.
- **Reproduction:** schedule in a timezone on spring-forward gap (e.g. nonexistent wall-clock time), compare generated local date/time to documented policy.
- **Expected / actual:** deterministic validated handling; direct `tzinfo` attachment may normalize to an unexpected UTC/local time.
- **Impact:** dose may appear at a surprising time around DST transitions.
- **Recommended fix:** explicitly detect valid wall-time folds/gaps and test representative zones. **Dependency:** timezone policy.
- **Severity / verification:** MEDIUM; not experimentally reproduced.

### MED-002 — MEDIUM — Medication editing and named-record update flows lack verification/CRUD parity

- **Feature / status:** medication/profile CRUD / **Partially implemented**.
- **Evidence/location:** medication has POST/PUT but no hard DELETE; allergy/condition collection routes only GET/POST/DELETE at `backend/app/main.py:320-328`; UI only offers add/remove (`frontend/src/main.tsx:1934-2092`).
- **Reproduction:** attempt to edit an allergy or condition; no edit control/endpoint. Medication delete action only sets status to discontinued.
- **Expected / actual:** requested lifecycle includes edit/delete or clear archive semantics; named medical records cannot be edited, and medication cannot be deleted.
- **Impact:** corrections require delete/recreate; retained wrong records may persist.
- **Recommended fix:** decide audited archive/deletion and update semantics; add tests. **Dependency:** data retention policy.
- **Severity / verification:** MEDIUM; confirmed by route/UI inventory.

### REM-001 — MEDIUM — Reminders depend on an active browser page

- **Feature / status:** reminders / **Confirmed limitation, documented**.
- **Evidence/location:** `frontend/src/main.tsx:239-271`; interval in mounted React effect, local Notification API; settings text at lines 2185-2195 explicitly disclaims closed-browser support.
- **Reproduction:** close browser/app at scheduled time; no worker or server push remains to deliver notification.
- **Expected / actual:** background delivery would require service worker push or server scheduler; current reminders only poll while app runs and may be throttled in inactive tabs.
- **Impact:** user may not receive a reminder when relying on it as an alarm.
- **Recommended fix:** keep limitation prominent; if reliable reminders are required, implement and verify push/background service. **Dependency:** hosting/push architecture.
- **Severity / verification:** MEDIUM; confirmed in source; actual inactive-tab delivery untested.

### AI-001 — HIGH — AI responses are not clinically verified and can be wrong

- **Feature / status:** medical assistant / **Confirmed inherent limitation**.
- **Evidence/location:** `backend/app/main.py:517-552`; one Gemini completion prompt; no medical source retrieval/citation, response validation, or clinical evaluation.
- **Reproduction:** provider returns generated answer; no evidence checker or source citation path runs.
- **Expected / actual:** high-risk medication guidance needs validated source-backed controls; current model output relies on prompt instruction alone.
- **Impact:** users could act on an incorrect or incomplete response despite disclaimers.
- **Recommended fix:** do not market as medical decision support; define validated knowledge/safety scope and clinician-reviewed evaluation before expanding use. **Dependency:** product/clinical safety governance.
- **Severity / verification:** HIGH; confirmed architecture risk, not a particular harmful response.

### AI-002 — MEDIUM — Assistant cannot answer stock/history questions reliably

- **Feature / status:** personalization / **Confirmed context gap**.
- **Evidence/location:** `backend/app/main.py:526-538`; selectable categories exclude stock transactions; dose context is limited to latest 80 rows and no date filtering; history prompt includes only prior user messages.
- **Reproduction:** with consent, ask low-stock question; no stock balance/ledger is included. Ask beyond the retained 80 dose events; context omits older entries. Follow-up cannot use prior assistant answer.
- **Expected / actual:** stated examples should be answered from the correct database facts/history; assistant lacks stock context and bounded history is incomplete.
- **Impact:** fabricated or stale personalized answers possible.
- **Recommended fix:** only advertise/answer queries backed by explicit scoped facts; add query-specific retrieval and preserve both conversation roles. **Dependency:** AI-001 safety evaluation.
- **Severity / verification:** MEDIUM; confirmed from prompt construction.

### AI-003 — MEDIUM — Consented context sends bulk selected categories

- **Feature / status:** AI privacy/data minimization / **Confirmed**.
- **Evidence/location:** `backend/app/main.py:526-538`; selected record categories serialized, up to 80 rows each; knowledge excerpts up to three × 3000 characters.
- **Reproduction:** enable personal context and a category; ask an unrelated question; category rows are still appended wholesale.
- **Expected / actual:** data sent should be limited to records relevant to the current question; current code includes broad selected-category context.
- **Impact:** more sensitive health information reaches Gemini than needed for a specific prompt.
- **Recommended fix:** query-specific, minimal context selection and clear disclosure; measure payload bounds. **Dependency:** AI context redesign.
- **Severity / verification:** MEDIUM; source confirmed; provider payload was synthetic in test.

### RAG-001 — LOW — Knowledge retrieval is keyword ranking, not trusted medical RAG

- **Feature / status:** knowledge base / **Confirmed lexical retrieval**.
- **Evidence/location:** `backend/app/main.py:526-538, 488-499`; simple word occurrence score; user TXT/Markdown only; no citations/embeddings/verified sources.
- **Reproduction:** upload document and ask overlapping-keyword question with consent; top excerpts are injected, without source attribution in response.
- **Expected / actual:** users may interpret “knowledge base” as medical evidence; actual docs are unverified user content and answer citations absent.
- **Impact:** unverified or prompt-injected documents can influence generated output; source cannot be audited from answer.
- **Recommended fix:** retain unverified labeling; if clinical retrieval is needed, curate sources, cite exact documents, and evaluate retrieval. **Dependency:** AI-001.
- **Severity / verification:** LOW; implementation classification confirmed; retrieval response not separately tested.

### SAFE-001 — HIGH — Safety dashboard is not medication interaction/allergy clearance

- **Feature / status:** medication safety / **Confirmed limited checks**.
- **Evidence/location:** `backend/app/main.py:410-415`; exact lowercased string grouping and allergy substring; explicit unresolved RxNorm/no interaction database. UI `frontend/src/main.tsx:1758-1834` says checks unavailable.
- **Reproduction:** use brand/generic synonym, ingredient alias, cross-reactive allergy, or interaction case; no terminology resolution/interaction source is queried.
- **Expected / actual:** comprehensive validated warning check; actual checks are crude name comparisons only, without conditions or interactions.
- **Impact:** absent warning can be mistaken for absence of risk even though UI disclaimer mitigates this.
- **Recommended fix:** maintain explicit unavailable state; do not label medications safe; only add checks with an appropriate authoritative interaction source and validation. **Dependency:** clinical source selection and AI-001 governance.
- **Severity / verification:** HIGH; behavior confirmed in code and UI.

### STOCK-001 — MEDIUM — Ledger allows negative balances and untyped quantities

- **Feature / status:** inventory / **Confirmed**.
- **Evidence/location:** `backend/app/main.py:161, 350-353, 386-392`; negative adjustments allowed and dose deductions proceed irrespective of balance; unit is free text.
- **Reproduction:** mark dose taken with no stock or adjust stock below zero; balance can be negative. Use mismatched unit and dose values.
- **Expected / actual:** medication adherence should remain recordable, but stock should clearly signal uncertainty/negative inventory and consistent units; API permits balance below zero and does not enforce unit dimensions.
- **Impact:** refill estimate/low-stock interpretation can be inaccurate; taking is correctly not blocked.
- **Recommended fix:** keep dose status independent; add unit/stock warnings and explicit balance semantics. **Dependency:** no blocking dependency.
- **Severity / verification:** MEDIUM; source and browser negative stock result verified.

### OCR-001 — MEDIUM — Uploaded prescription history/files have no deletion path

- **Feature / status:** prescription lifecycle/privacy / **Confirmed missing**.
- **Evidence/location:** `backend/app/main.py:417-487`; upload/extract/confirm routes only; no list/delete route or file cleanup. UI scanner clears local state after confirm, but stored record/file remains.
- **Reproduction:** upload a prescription; navigate away or confirm; no history or delete control exists.
- **Expected / actual:** user can review/delete source health documents and associated file; files persist indefinitely unless manually removed outside app.
- **Impact:** unnecessary retention of sensitive prescription images; orphan files possible.
- **Recommended fix:** implement documented retention and deletion lifecycle before real patient use. **Dependency:** retention policy/object storage design.
- **Severity / verification:** MEDIUM; route/UI inventory confirms.

### API-001 — MEDIUM — HTTP integration test stalls

- **Feature / status:** verification harness / **Confirmed reproducible test stall**.
- **Evidence/location:** `backend/tests/test_http.py`; pytest stops at `test_http_account_and_medication_isolation` with no assertion output. Reproduced with 25-second timeout; full suite also timed out there. Browser tests independently pass comparable account and medication flows.
- **Reproduction:** run `PYTHONPATH=backend pytest -vv backend/tests/test_http.py`; process remains at test case until timeout.
- **Expected / actual:** test should finish/pass or fail with actionable assertion; actual no completion.
- **Impact:** backend HTTP auth/isolation suite is not reliable in current runtime; full suite cannot report clean result.
- **Recommended fix:** isolate async ASGI client/test dependencies and diagnose hang; retain Playwright as separate evidence. **Dependency:** test harness investigation.
- **Severity / verification:** MEDIUM; confirmed in this environment (Python 3.14.10, pytest 8.4.2, httpx installed).

### PERF-001 — LOW — Large initial JS bundle and repeated refetches

- **Feature / status:** performance / **Confirmed measured bundle and source pattern**.
- **Evidence/location:** `frontend/src/main.tsx` imports screens/libraries in one entry; `QueryClient` mutation cache globally invalidates all queries near file end. Build output 665.34 kB minified.
- **Reproduction:** `cd frontend && npm run build`; Vite warns chunk exceeds 500 kB. Any successful mutation invalidates all queries.
- **Expected / actual:** split route/libraries and invalidate affected data; current app ships one large JS entry and refetches broadly.
- **Impact:** slower first load and extra backend requests on larger datasets.
- **Recommended fix:** measure production load and query behavior; consider route-level splitting and targeted invalidation. **Dependency:** none.
- **Severity / verification:** LOW; bundle measured; runtime impact not quantified.

### UX-001 — LOW — Chat history selector disappears on narrow screens

- **Feature / status:** responsive UX / **Confirmed CSS behavior, visual impact unverified**.
- **Evidence/location:** `frontend/src/styles.css:1035-1038` hides `.chat-list` at max-width 900px.
- **Reproduction:** open Assistant at viewport width ≤900px; history sidebar is not rendered visibly.
- **Expected / actual:** user can switch conversations on mobile; selector is hidden with no replacement control found.
- **Impact:** existing conversations cannot be selected from narrow view.
- **Recommended fix:** provide a compact history control; verify actual mobile layout/accessibility. **Dependency:** visual review.
- **Severity / verification:** LOW; CSS/source confirmed; browser viewport not tested.

### UI-002 — LOW — Dashboard upcoming empty state is unreachable

- **Feature / status:** dashboard empty state / **Confirmed UI logic issue**.
- **Evidence/location:** `frontend/src/main.tsx:470-482`; the filtered array is mapped and then tested with `|| <Empty ...>`; an empty array is truthy in JavaScript.
- **Reproduction:** use an account with no upcoming dose events today; the list renders no row and no “No upcoming doses today” message.
- **Expected / actual:** show empty-state message when the filtered list has length zero; actual fallback does not render.
- **Impact:** dashboard card appears blank, which can look like a loading or data failure.
- **Recommended fix:** branch on array length before mapping and verify with a no-schedule account. **Dependency:** none.
- **Severity / verification:** LOW; confirmed by source semantics; no-schedule UI case not separately run.

### DATA-001 — LOW — Relative storage paths depend on launch directory

- **Feature / status:** persistence configuration / **Confirmed**.
- **Evidence/location:** `backend/app/main.py:44-51, 265-267`; SQLite URL and upload dir defaults are relative; startup creates `./data` relative to process working directory.
- **Reproduction:** launch Uvicorn from different directories without env override; different DB/upload location may be selected.
- **Expected / actual:** stable data location independent of shell cwd; actual defaults vary by cwd.
- **Impact:** apparent missing records or split databases when launch command changes.
- **Recommended fix:** use absolute configured paths and log only resolved non-sensitive paths at startup. **Dependency:** deployment config.
- **Severity / verification:** LOW; source confirmed.

## 11. Deployment readiness and repair roadmap

| Use | Assessment |
|---|---|
| Local demonstration | **Ready**, if dependencies exist, local DB path is understood, and demo records are synthetic/labelled |
| Access from another device | **Not with `run-local.sh`**; loopback binding must change and firewall/LAN/API origin configured intentionally |
| Public hosting | **Technically deployable, not ready as-is**; require secret management, secure cookies, HTTPS, restrictive CORS, rate limits, persistent encrypted DB/files, backup/retention/deletion plan, monitoring, and tested provider limits |
| Production medication use | **Not recommended**; AI/safety and reminder guarantees are insufficient for clinical or alarm reliance |

Production components: frontend static hosting or same-origin FastAPI dist serving; FastAPI API; PostgreSQL persistent volume/service; private persistent encrypted object storage for prescriptions; HTTPS reverse proxy; secure secret injection for `JWT_SECRET`, `GEMINI_API_KEY`, `POSTGRES_PASSWORD`, `CORS_ORIGINS`, and `VITE_API_URL` at build; backups, retention/deletion, rate limiting and monitoring. A frontend-only deployment cannot serve protected records/Gemini.

Recommended phases (not executed):

1. **Startup/security blockers:** fail-closed secret config, Secure cookies, HTTPS/CORS deployment config, rate limiting; resolve HTTP test stall.
2. **Database/core medication:** stable absolute persistence paths, migrations/constraints, named-record edit/delete policy, duplicate policy, deletion/retention lifecycle.
3. **Scheduling/dose/stock/reminders:** consistent overdue/missed semantics, DST gap tests, negative-stock/unit messaging, clarify reminder limits or build verified push.
4. **AI personalization:** scope context to query, add exact stock/history retrieval only where supported, include conversation roles, minimize payload, clinical safety evaluation and response boundaries.
5. **Prescription OCR:** add history/delete/retention, test invalid/blurred/handwritten/rate-limit/malformed outputs; keep explicit review boundary.
6. **Safety/privacy:** authoritative interaction source and terminology mapping only if suitable; otherwise make unavailable state prominent; add data retention, account deletion, access controls and provider disclosure.
7. **UI/responsiveness:** mobile chat history access; viewport/keyboard/screen-reader/error-state review.
8. **Integration/deployment:** end-to-end full synthetic workflow, restart persistence, timezone/notification/provider integration tests, load/query measurements, production configuration verification.

## 12. Exact run commands

```bash
# Install once (requires Python 3.11+, Node 20+, network for uncached packages)
cp .env.example backend/.env
python -m venv .venv
. .venv/bin/activate
pip install -r backend/requirements.txt
cd frontend && npm install && cd ..

# Development, terminal 1
cd backend
uvicorn app.main:app --reload

# Development, terminal 2
cd frontend
npm run dev
# Open http://localhost:5174 (API default http://localhost:8000)

# One-command local build + server from project root
./run-local.sh
# Open http://localhost:8000; server is bound to this computer only.

# Existing checks
PYTHONPATH=backend pytest -q backend/tests
cd frontend && npm run build
cd frontend && npm test

# Optional PostgreSQL migration/deployment path (configure DATABASE_URL first)
cd backend && alembic upgrade head
```

**Audit conclusion:** the implementation is a credible working demonstration with several genuinely connected workflows. It is not yet a complete or dependable medication management system for real-world reliance: dose lifecycle consistency, server deployment security, reminder guarantees, safety coverage, and AI evidence controls remain the highest-priority boundaries.
