# MediMate AI Web — Phase 1 Repair Report

**Completed:** 2026-12-09  
**Scope:** Core web medication management only. No Android code, AI prompt/chat logic, OCR behavior, safety rules, deployment, or visual redesign was changed. All test records and databases used for verification were synthetic and isolated under `/tmp`. The existing application database and prescription files were not opened, migrated, or modified.

## Summary

Phase 1 core repairs are complete. The unchanged HTTP test now passes in the current unrestricted runtime; the earlier stall was caused by the prior sandbox preventing AnyIO from starting a worker thread for FastAPI synchronous dependencies. Dose status is now persisted consistently; timezone transitions have an explicit policy; allergies and conditions can be edited; inventory records units and distinguishes unknown stock from a counted zero; SQLite paths are anchored to the backend directory; and the dashboard empty state and mutation error handling are repaired.

**Verification:** complete backend suite **15 passed**; TypeScript check **passed**; production build **passed**; Playwright **3 passed**. Build still emits its pre-existing large JavaScript chunk warning. The Alembic CLI was not installed in the provided virtual environment; an Alembic dependency was added to `backend/requirements.txt`, but the Alembic command itself was not run. SQLite additive startup migration behavior and restart persistence were tested using synthetic files.

## Issues resolved and root causes

### API-001 — HTTP test stall

The test uses `httpx.AsyncClient` with `ASGITransport` and exercises synchronous FastAPI routes/dependencies. FastAPI delegates synchronous dependency work to AnyIO’s worker thread. In the previous restricted sandbox, the test stopped at its first request while AnyIO attempted `run_sync`; an isolated `anyio.to_thread.run_sync` also stalled there. The ASGI client, dependency versions, test database, and application lifecycle were not the cause. In the current unrestricted runtime, the same test and assertions pass in under a second. No assertions were removed and no client rewrite was needed. The test now additionally verifies allergy/condition edits and cross-account owner checks.

### MED-001 — overdue/missed dose semantics

Before repair, overdue was only computed as a dashboard-only `display_status`; `/api/doses` and the schedule screen still exposed the stored `upcoming` status. That made schedule/history, dashboard counts, and adherence disagree, and no missed-window policy existed.

Now one lifecycle reconciliation runs whenever doses are read:

1. Before the scheduled instant: `upcoming`.
2. At/after the scheduled instant, before the missed cutoff: `overdue`.
3. At/after the missed cutoff: `missed`.

The missed cutoff is `MISSED_DOSE_GRACE_MINUTES` (default `120`, zero or greater). Automatic transitions leave `recorded_at` empty. “Overdue · unconfirmed” and “Missed window · unconfirmed” are explicitly not claims about whether a person took a dose. A user can change an overdue/missed event to Taken, Skip, or Missed; user actions set `recorded_at`, and historical dose rows remain. Dashboard, schedule rows, history API (`GET /api/doses?day=...`), counts, and adherence denominator use the reconciled status. Dashboard and schedule queries refresh every 30 seconds independent of notification permission. When no API reads occur, transitions reconcile on the next read; there is no background scheduler.

Dose generation remains independent of notifications. The schedule/time unique constraint and nested insert guard remain. Schedule edits still remove stale future unconfirmed events and regenerate them; completed/user-recorded events remain historical.

### TIME-001 — DST gap/overlap handling

Schedule local times are converted through `resolve_local_datetime` and stored as UTC. Policy:

- Normal wall times map directly.
- Ambiguous fall-back wall times select the earlier UTC occurrence (the first occurrence).
- Nonexistent spring-forward wall times move forward by the DST gap while preserving their minute offset (for example, 02:30 becomes 03:30).
- Schedule times remain profile-local. Changing profile timezone re-reconciles future unconfirmed generated doses using the same local wall time; timestamps returned for display include the profile timezone.

Tests cover normal date, New York spring gap, fall overlap, recurring generation, timezone change, and stale future replacement.

### MED-002 — medical record management/lifecycle

Allergy and condition `PUT` endpoints now edit records through `owned(...)`, preserving user scoping; names are trimmed and blank names rejected. The Profile screen supports edit/save/cancel and renders add/update/delete errors. Successful changes invalidate cached queries so Safety and other dependent screens refresh. Medication lifecycle remains soft-state: Active, Paused, Completed, Discontinued; card actions expose these transitions and reactivation. No hard delete was added; medication history and dose events are retained. Schedule manager now distinguishes an active schedule blocked by a non-active medicine from a stopped schedule.

### STOCK-001 — unknown inventory, units and audit

- Dose intake remains independent of stock and commits dose status plus its stock ledger entry within the same database transaction.
- Repeated Taken does not deduct twice. Correcting Taken writes a linked `dose_reversal`; repeated correction does not double restore.
- Each new ledger entry records a unit and, for dose entries, the dose event ID. A supplied unit that differs from the medicine’s dose unit is rejected with 422.
- `inventory_count` accepts zero, which establishes a known zero balance. If no opening addition/count exists, balance is `Unknown`; dose-only history does not imply a known opening quantity.
- Negative ledger balance is preserved and flagged; it is never clamped. Existing ledger rows remain intact. Older rows whose unit cannot be proven remain visibly unit-unverified instead of silently being assigned a unit.
- Manual stock can be added, adjusted, or set to an explicit counted balance. UI shows unknown, unit-review, and negative states.

### DATA-001 — stable persistence and SQLite constraints

The previous SQLite and upload defaults were relative to process working directory. Relative SQLite paths now resolve from `backend/`, preserving the documented/existing local default `backend/data/medimate.db`; relative uploads resolve to `backend/uploads`. `.env` discovery is deterministic (backend `.env`, then project `.env`), with actual environment variables retaining precedence. Alembic now reads the same resolved `DATABASE_URL` as the app.

SQLite connections now enable `PRAGMA foreign_keys=ON`. Existing declared delete actions were not changed. An isolated test verifies deleting a schedule applies the existing `SET NULL` behavior while retaining its dose event. There are no hard-delete medication or account endpoints. Existing database rows were not scanned for orphans and no unverified cascade cleanup was run.

Stock audit schema additions are non-destructive: nullable `dose_event_id` and `unit` with empty default. Existing values/rows remain; blank legacy units are surfaced as requiring review. SQLite startup applies missing columns/index additively. Alembic revision `0002_phase1_stock_audit` carries the same additions for managed deployments. No migration was applied to the existing application DB. Downgrade deliberately refuses to discard audit fields.

### UI-002 and operation errors

The dashboard checked an empty mapped array with `||`, but empty arrays are truthy in JavaScript. It now checks filtered result length and shows a meaningful “No doses are scheduled” action hint. The browser test verifies this for an account with no schedules. Allergy/condition direct promises now catch and display errors; medication mutations already use the app mutation notice and inline form errors.

## Files changed

- `backend/app/main.py` — stable paths, SQLite FK policy, additive schema compatibility, missed-dose reconciliation, DST resolution, timezone-aware dose payloads, editable named records, unit-aware stock ledger and lifecycle calculations.
- `backend/alembic/env.py` — migration URL uses the app’s resolved database URL.
- `backend/alembic/versions/0002_phase1_stock_audit.py` — additive unit and dose-event audit fields.
- `backend/requirements.txt` — declares Alembic, already referenced by the repository migration workflow.
- `backend/.env.example`, `.env.example` — documented missed-dose setting.
- `backend/tests/test_http.py` — edit and owner-isolation assertions for allergies/conditions.
- `backend/tests/test_phase1_core.py` — dose lifecycle, DST, reconciliation, stock, additive upgrade, SQLite FK and process-restart tests.
- `frontend/src/main.tsx` — dashboard empty state/attention statuses, profile-local time rendering, medication lifecycle actions, stock known/unknown/count UI, allergy/condition editing and operation errors, query refresh interval.
- `frontend/e2e/workflows.spec.ts` — empty state, stock deduction/reversal, schedule editing/discontinuation history and medical-record edit workflows.
- `README.md` — missed-window policy, DST policy, stable paths and migration note.
- `MEDIMATE_PHASE1_REPAIR_REPORT.md` — this report.

No Android files or existing user records were changed. No schema migration was applied to a non-test database.

## Tests and actual results

Commands below were run from repository root unless shown otherwise. Backend verification used a new SQLite DB and upload directory under `/tmp`; the Playwright config uses its existing isolated `/tmp/medimate-e2e.db`.

| Command | Result |
|---|---|
| `DATABASE_URL=sqlite:////tmp/medimate-phase1-final-suite.db UPLOAD_DIR=/tmp/medimate-phase1-final-suite-uploads DEMO_MODE=false JWT_SECRET=phase1-synthetic-test-secret PYTHONPATH=backend .venv/bin/pytest -q backend/tests` | **15 passed** in 2.43 s. 3 warnings: FastAPI `on_event` deprecation and Google SDK typing deprecation. |
| `PYTHONPATH=backend .venv/bin/pytest -q backend/tests/test_phase1_core.py` | **8 passed**; DST, missed-window, schedule reconcile, stock, additive schema and restart cases. |
| `PYTHONPATH=backend .venv/bin/pytest -q backend/tests/test_http.py` | **1 passed**; includes named-record edit and cross-user rejection. |
| `cd frontend && npx tsc -b --pretty false` | **Passed**. |
| `cd frontend && npm run build` | **Passed** TypeScript and Vite production build. Vite retains a >500 kB chunk warning (final JS 668.86 kB minified, 193.72 kB gzip). |
| `cd frontend && npm test` | **3 passed** in 5.8 s: workspaces/profile/consent/empty state; medication/schedule/stock correction/reconciliation/discontinuation history; allergy/condition edit. |
| `PYTHONPATH=backend .venv/bin/python -m compileall -q backend/app backend/tests` | **Passed**. |
| Restart persistence regression | **Passed**: data written to an isolated SQLite file was read after engine disposal and again by a new Python process calling app startup from another working directory. |
| Alembic CLI smoke | **Not run**: Alembic was absent from the provided `.venv`; the dependency is now declared in requirements. No environment package was installed. The application’s SQLite additive startup helper was exercised against a synthetic legacy table and preserved its row. |

### Browser workflow coverage

1. Registration and profile save are covered by existing browser workflow.
2. Allergy create/edit and condition create/edit are covered in the new browser test.
3. Medication add and schedule create are covered; schedule local time is edited and stale future dose is reconciled.
4. Known stock is added; Taken reduces it once; repeated Taken does not double-deduct; correction to Skip restores stock.
5. Discontinuing the medicine retains the past skipped dose while removing the future generated event; schedule is labeled as blocked by medication status.
6. An account without any schedule displays the dashboard empty-state text.
7. Restart persistence is validated with a fresh app process and isolated DB test, not by restarting the shared Playwright web server mid-test.
8. Deterministic overdue/missed timing and DST transitions are verified in backend regressions rather than waiting in a browser for clock time to elapse.

## Remaining limitations

- Automated missed-window reconciliation occurs on dashboard/dose API reads; no background scheduler mutates dose states while the application has no requests. This is separate from reminders and does not depend on notification permission.
- The system cannot know whether an unconfirmed dose was actually taken. Automated `missed` means not confirmed by the configured cutoff only. UI communicates this; the app does not infer actual intake.
- Existing stock transactions have no trustworthy historic unit field. They are preserved and flagged; users may need to count/reconcile stock before relying on balance.
- Managed Alembic migration execution was not verified because Alembic was not installed in the current environment. Install from updated requirements before using `alembic upgrade head` on a managed database. No production or existing user DB was migrated during this work.
- SQLite startup compatibility is additive and tested. Existing orphan records, if any, were not inspected or removed. Existing cascade declarations were not changed.
- UI browser verification used desktop Playwright defaults; tablet/mobile viewport and accessibility audits were not part of Phase 1.
- AI assistant, OCR, safety assessment, notification delivery architecture, security/deployment hardening, and the large frontend bundle remain outside this phase.
- FastAPI startup emits an `on_event` deprecation warning; this was not refactored because it is unrelated to Phase 1.

## Exact commands to run the website

Install dependencies once (Python 3.11+, Node 20+):

```bash
cp .env.example backend/.env
python -m venv .venv
. .venv/bin/activate
pip install -r backend/requirements.txt
cd frontend && npm ci && cd ..
```

Development, two terminals:

```bash
cd backend
uvicorn app.main:app --reload
```

```bash
cd frontend
npm run dev
```

Open `http://localhost:5174`; API defaults to `http://localhost:8000`. Configure `MISSED_DOSE_GRACE_MINUTES` in backend environment to change the automatic unconfirmed window; default is 120 minutes.

One-command local build and server from repository root:

```bash
./run-local.sh
```

Open `http://localhost:8000`. The process must remain running. The web server is bound to `127.0.0.1` by the existing script.

Regression commands:

```bash
DATABASE_URL=sqlite:////tmp/medimate-phase1-tests.db \
UPLOAD_DIR=/tmp/medimate-phase1-uploads DEMO_MODE=false \
JWT_SECRET=synthetic-test-secret PYTHONPATH=backend \
.venv/bin/pytest -q backend/tests

cd frontend && npx tsc -b --pretty false && npm run build && npm test
```

## Completion

Phase 1 is complete within the requested scope. No implementation changes outside Phase 1 have been started. Awaiting approval before proceeding further.
