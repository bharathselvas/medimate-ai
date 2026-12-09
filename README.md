# MediMate AI

MediMate AI is a local-first medication companion with a FastAPI backend and a
Flutter client. The client reads personal data from the configured backend; it
does not seed medications, profile details, schedules, or health statistics.

## Project structure

```text
backend/                 FastAPI API, SQLite persistence, Gemini/RAG services
frontend/
  lib/core/              API configuration, Dio, routing, theme and widgets
  lib/features/          Home, medicines, prescriptions, reminders, assistant,
                         safety and profile features
  test/                  Widget, model and repository tests
```

## Run the backend

In one terminal:

```bash
cd backend
source .venv/bin/activate
alembic upgrade head
python -m app.main
```

The backend listens at `http://127.0.0.1:8000` by default. Configure its
environment in `backend/.env`; Gemini credentials belong only in the backend.
See [backend/README.md](backend/README.md) for backend setup and API details.

## Flutter setup and run

The frontend is built for Flutter 3.50+ and Dart 3.14+. Install Flutter and the
Android/Linux toolchains, then:

```bash
cd frontend
flutter pub get
```

Run on Linux desktop in another terminal while the backend is running:

```bash
cd frontend
flutter run -d linux \
  --dart-define=API_BASE_URL=http://127.0.0.1:8000/api/v1
```

For an Android emulator, the default API address uses Android's host bridge
(`10.0.2.2:8000`). To set it explicitly:

```bash
flutter run -d emulator-5554 \
  --dart-define=API_BASE_URL=http://10.0.2.2:8000/api/v1
```

For a USB-connected Android device, use ADB reverse so the backend can remain
bound to the local machine:

```bash
$HOME/Android/Sdk/platform-tools/adb devices
$HOME/Android/Sdk/platform-tools/adb reverse tcp:8000 tcp:8000
cd frontend
flutter run -d <device-serial> \
  --dart-define=API_BASE_URL=http://127.0.0.1:8000/api/v1
```

`API_BASE_URL` is a build-time override. Without it, Android emulator builds
use `http://10.0.2.2:8000/api/v1`; Linux desktop uses
`http://127.0.0.1:8000/api/v1`. Cleartext HTTP is enabled only in the Android
debug manifest for local development.

## Flutter architecture and dependencies

The app uses Riverpod providers for repositories and asynchronous state, Dio
for centralized JSON/multipart networking and safe connection errors, and
GoRouter for responsive bottom-navigation/rail destinations. Each feature
keeps its API models, repository, providers, and screens separate.

| Package | Use |
|---|---|
| `flutter_riverpod` | State and dependency management |
| `dio` | HTTP, timeouts, JSON and multipart requests |
| `go_router` | App navigation |
| `file_picker` | Cross-platform prescription image selection |
| `material_ui` | Material 3 widgets for the installed Flutter SDK |
| `timezone` | Profile-timezone dates and event-time scheduling |
| `flutter_local_notifications` | Android local medication reminders |
| `permission_handler` | Notification permission state and app settings |
| `shared_preferences` | Local reminder preferences |

## Connected backend features

- Home reads medications and today's dose events, shows the next pending dose,
  and summarizes recorded dose progress.
- My Medicines lists, searches, and filters backend medication records by
  status. It supports manual medication creation, editing, and confirmed status
  changes without deleting medication history.
- Medication details read schedules, dose history, stock balance, stock
  transactions, and the saved RxNorm identity-resolution result.
- Schedule management supports multiple recurring schedules per medicine,
  dose/time/weekdays, date bounds, editing, and activation/deactivation. The
  backend profile timezone governs schedule generation; the client does not
  calculate dose occurrences.
- Reminders reads the backend's today endpoint, requests idempotent generation
  for today's real active schedules, and supports taken, skipped, missed, and
  status-correction actions. Dose status and any stock deduction or reversal
  remain backend-owned.
- Local reminders synchronize upcoming backend-generated dose events across a
  30-day horizon at startup, after schedule/status changes, on app resume, and
  when the user requests synchronization. Notification taps open the matching
  dose record and refresh its current backend status; tapping never marks a
  dose taken. Configure them from the notification icon on Reminders. Medicine
  names are hidden in notification text by default.
- Dose history is read from real backend events and can be filtered by date
  range and status. Adherence is taken divided by taken + skipped + missed;
  pending doses are excluded, and the percentage is omitted until the
  denominator is nonzero.
- Stock balance, thresholds, additions, and adjustments use the backend stock
  ledger; the client does not calculate or deduct stock.
- Medication identity lookup displays RxNorm results and only attaches
  provider-resolved ingredients when the user explicitly selects them.
- AI Assistant creates chat sessions, sends messages, reads history, and
  renders citations returned by the backend.
- Safety reads `/api/v1/safety/assessment` and labels unavailable checks
  explicitly; missing interaction data is never displayed as a safe result.
- Profile reads `/api/v1/profile`, allergies, and conditions.
- Prescription Scan uploads an image and requests extraction. Extracted items
  remain unconfirmed; the app does not call the confirmation endpoint.

## Checks

```bash
cd frontend
dart format lib test
flutter analyze
flutter test
```

## Current limitations

The client has no authentication or multi-user support, offline cache, or
profile editing. Android notifications use inexact alarms, so Android may delay
delivery; OEM battery-management policies can further limit background
delivery. Android 13+ notification permission must be granted. Reboot
rescheduling is registered, and the app synchronizes again on startup and
resume. The app deliberately does not request exact-alarm permission. Dose
generation and status changes require a reachable backend; correction and
stock-ledger behavior use the backend response as the source of truth. Refill
estimates are shown only when supplied by the backend. Prescription extraction
requires the backend's Gemini configuration and always needs human review.
Drug-drug interaction data remains unavailable unless a verified backend
provider is configured. Keep the unauthenticated backend on a trusted local
network.
