# MediMate AI — Standalone Android Architecture Audit

## Executive summary

The project is a Flutter presentation/client application backed by a separately
running FastAPI service. Flutter currently owns navigation, screens, form
validation, state presentation, image selection, and Android notification
delivery. FastAPI owns the durable SQLite database, medication and schedule
rules, dose generation and transitions, stock ledger, prescription image files
and Gemini extraction, chat persistence and prompt construction, ChromaDB RAG,
RxNorm lookups, and safety assessment. The client cannot operate as specified
when the backend is absent: its repositories use HTTP throughout, and reminder
synchronization explicitly asks the backend to generate and return dose events.

The migration is feasible without a wholesale UI redesign. Keep the existing
screens, router, theme, models where their domain meaning remains useful, and
Android notification platform integration. Replace API-backed repositories
with local database-backed repositories and move each required business rule
into Dart. The primary parity risks are transactional dose/stock updates,
timezone-aware schedule generation, prescription-review integrity, chat/RAG
source provenance, and safety wording. The current backend tests document these
rules well, but Flutter tests mostly validate mocked HTTP contracts and widget
flows—not local persistence or real Android behavior.

**Audit verification:** backend suite: 126 passed (two third-party deprecation
warnings); Flutter analyze: no issues; Flutter suite: 96 passed when run
serially. An earlier concurrent Flutter analyze/test invocation collided in
the Flutter test runner and was not treated as the result. No APK was built for
this audit and no physical-device workflow was tested. The workspace shown to
the audit does not contain Git metadata, so branch history and change
attribution are not available.

## 1. Current architecture

```text
Flutter Android app (Riverpod, GoRouter, Dio)
    ├── UI and forms
    ├── API repositories and JSON models
    ├── notification platform adapter
    └── image picker
             │ HTTP / multipart
             ▼
FastAPI /api/v1
    ├── SQLAlchemy + SQLite (profile, medicines, schedules, etc.)
    ├── private prescription image files
    ├── Gemini chat / prescription extraction / embeddings
    ├── ChromaDB persistent vector store
    └── RxNorm HTTP identity lookup
```

The Flutter code is under `frontend/lib/`. `main.dart` starts a Riverpod
`ProviderScope`; `app.dart` owns the lifecycle hook that initializes reminders
and refreshes them after resume/locale change. `core/routing/app_router.dart`
defines five shell destinations and the feature routes. Riverpod providers
compose repositories, but repositories are coupled to `ApiClient`/Dio.
`core/config/app_config.dart` selects a backend URL at compile time or defaults
to the Android emulator host bridge (`10.0.2.2`) and otherwise loopback.

The Python backend is under `backend/app/`, with Alembic revisions in
`backend/alembic/versions/`. Its current migration head is
`d8b1c9a4016e` (drug identity and interaction-provider foundation). SQLite is
created/configured by `backend/app/database/session.py`; application data
includes the database, private prescription images, and Chroma persistence.
The backend tests cover API validation and many business rules, including
schedule/DST behavior, atomic stock effects, prescription review and
confirmation, chat idempotency, RAG source validation, and explicit unavailable
safety checks.

Current Flutter dependencies include Riverpod, Dio, GoRouter, timezone,
`flutter_local_notifications`, permission_handler, shared_preferences,
image_picker, and Markdown rendering. There is no local SQLite/ORM dependency
in `frontend/pubspec.yaml`. Existing `frontend/test/` tests use fixture HTTP
adapters and fake notification platforms.

## 2. Feature preservation matrix

| Area | Status for standalone app | Evidence and migration notes |
|---|---|---|
| Navigation, theme, common feedback widgets | **Can keep** | Router, theme and widgets are not tied to backend data contracts. |
| Home dashboard | **Needs modification** | UI composes medication, doses, profile, low stock and safety providers. Preserve layout; reimplement provider sources and refresh/invalidation semantics locally. |
| Medication list, detail, add/edit | **Needs modification** | Screens/forms can largely remain, but CRUD, status transitions, detail aggregates, identity state, and stock calls use `MedicationRepository` HTTP routes. |
| Schedules and dose timeline/history | **Needs modification** | UI and date/time controls are reusable. Backend currently defines recurrence expansion, timezone conversion, generated event uniqueness, and status rules. Implement those in a tested Dart domain/service layer. |
| Dose Taken/Skipped/Missed | **Needs modification** | Screens already call a repository and display backend statuses. Local transition rules must be transactional with stock and preserve actual-taken timestamps/correction behavior. |
| Stock and refill summary | **Needs modification** | UI and stock value models are reusable. Stock is a transaction ledger, not a mutable quantity; port ledger rules, unit validation, low threshold and schedule-based estimate behavior. |
| Prescription scan/review/history | **Needs modification** | Image picker, preview and review UI can be reused. Currently upload/extraction/review/confirmation are server operations; image bytes are uploaded to Python and OCR is a Gemini API call there. Local files, local metadata, direct Gemini request, and confirmation transactions are required. |
| Profile, allergy, condition | **Needs modification** | Forms and screens can remain. Repositories currently read/write API records; singleton profile, duplicate-name validation, date/timezone validation and data persistence move into local repositories. |
| Notifications | **Needs modification** | Android plugin adapter, permission gateway, settings and preference store are reusable. `ReminderNotificationService` currently calls `/dose-events/generate`, `/dose-events`, `/medications`, and schedule endpoints. Replace those requests with local repository queries and schedule calculation. |
| Assistant chat UI and Markdown/citations | **Needs modification** | Chat screen, render models and citation UI are mostly reusable. Sessions, messages, prompt-context collection, emergency handling, request IDs, source validation and response persistence currently live in Python; use local tables and Dart service. |
| Safety dashboard | **Needs modification** | The screen clearly distinguishes partial/unavailable outcomes and does not claim “all safe.” Preserve this conservative presentation. Its assessment currently depends on backend RxNorm resolution and interaction provider status; local implementation must not infer clinical safety. |
| Medication identity lookup | **Must be rewritten / external dependency** | Existing resolution is in Python and calls RxNorm over HTTPS. A Dart client would need a documented public API integration, bounded networking, explicit ambiguity handling, caching and updated privacy/error policy. No identity database is bundled. |
| Drug interaction screening | **Must remain unavailable unless a verified dataset is obtained** | Migration seeds RxNorm as terminology only (`structured_interactions=false`); backend explicitly reports that no verified interaction dataset is available. Do not copy UI or infer results as if a checker exists. |
| RAG | **Needs redesign** | Current ingestion, Gemini embeddings, Chroma vectors and source registry are backend-owned. A local text/citation corpus is feasible; current semantic vector search cannot simply be preserved without transferring chunks/vectors and maintaining compatible inference. |
| Backend health/API docs | **Remove from final app architecture** | Not a product feature for the standalone client. The Python backend can remain in the repository as a development/reference artifact during migration, but the APK must not require it. |

### Existing Flutter screens to preserve substantially

These are UI/navigation candidates, not promises that every screen is
drop-in-compatible. Keep their widgets and visual behavior where local domain
models preserve expected values and statuses:

- `frontend/lib/features/home/presentation/home_screen.dart`
- `frontend/lib/features/medications/presentation/medications_screen.dart`
- `frontend/lib/features/medications/presentation/medication_detail_screen.dart`
- `frontend/lib/features/medications/presentation/medication_form_screen.dart`
- `frontend/lib/features/medications/presentation/schedule_form_screen.dart`
- `frontend/lib/features/reminders/presentation/reminders_screen.dart`
- `frontend/lib/features/reminders/presentation/dose_history_screen.dart`
- `frontend/lib/features/reminders/presentation/notification_dose_screen.dart`
- `frontend/lib/features/reminders/presentation/reminder_settings_screen.dart`
- `frontend/lib/features/prescriptions/presentation/prescription_scan_screen.dart`
- `frontend/lib/features/prescriptions/presentation/prescription_review_screen.dart`
- `frontend/lib/features/prescriptions/presentation/prescription_history_screen.dart`
- `frontend/lib/features/assistant/presentation/assistant_screen.dart`
- `frontend/lib/features/safety/presentation/safety_screen.dart`
- `frontend/lib/features/profile/presentation/profile_screen.dart`
- `frontend/lib/core/routing/app_router.dart`
- `frontend/lib/core/theme/app_theme.dart`
- `frontend/lib/core/widgets/feedback_widgets.dart`
- `frontend/lib/app.dart` (retain lifecycle integration, replace reminder
  initialization/synchronization backend behavior)
- `frontend/lib/main.dart`

`frontend/lib/features/prescriptions/data/prescription_image_picker.dart` is
also reusable as the camera/gallery selection adapter. The current picker
returns an `XFile`; the new local repository must copy/commit selected images
into app-private storage rather than relying on a temporary picker path.

## 3. Exact Flutter files requiring replacement or modification

The following are directly coupled to API routes or backend JSON contracts and
must be changed or replaced. Grouped lists enumerate current source files.

**API endpoint configuration and transport**

- `frontend/lib/core/config/app_config.dart`
- `frontend/lib/core/network/api_client.dart`
- `frontend/lib/core/network/api_exception.dart`
- `frontend/lib/core/network/dio_provider.dart`

The final app should not select a FastAPI URL. A Gemini endpoint/client may
still need internet transport, but should be a separate, narrowly scoped client
rather than keeping an unused general-purpose backend client.

**Feature repositories, models, and provider wiring**

- Home: `features/home/data/home_repository.dart`,
  `features/home/data/dose_event.dart`, `features/home/providers.dart`
- Medication: `features/medications/data/medication_repository.dart`,
  `features/medications/data/medication.dart`,
  `features/medications/data/medication_management_models.dart`,
  `features/medications/data/management_refresh.dart`,
  `features/medications/providers.dart`
- Profile: `features/profile/data/profile_repository.dart`,
  `features/profile/data/profile_models.dart`,
  `features/profile/providers.dart`
- Prescriptions: `features/prescriptions/data/prescription_repository.dart`,
  `features/prescriptions/data/prescription_models.dart`,
  `features/prescriptions/data/prescription_errors.dart`,
  `features/prescriptions/providers.dart`
- Chat: `features/assistant/data/chat_repository.dart`,
  `features/assistant/data/chat_models.dart`, `features/assistant/providers.dart`
- Safety: `features/safety/data/safety_repository.dart`,
  `features/safety/data/safety_assessment.dart`,
  `features/safety/providers.dart`
- Reminders: `features/reminders/data/reminder_notifications.dart`,
  `features/reminders/data/profile_time.dart`, `features/reminders/providers.dart`

The forms and screens may need smaller edits where they use server-generated
IDs, backend-specific error codes, success statuses, refresh calls, or the
server's unresolved identity/safety messages. `features/reminders` must no
longer depend on `ApiClient` or `ProfileRepository` to schedule alarms.
`app.dart` lifecycle callbacks should continue to refresh permissions/timezone
and reconcile upcoming notifications against local schedule data.

**Existing Flutter tests to update and extend**

- `frontend/test/repositories_test.dart`
- `frontend/test/api_models_test.dart`
- `frontend/test/support/fixture_adapter.dart`
- `frontend/test/medication_management_test.dart`
- `frontend/test/schedule_dose_test.dart`
- `frontend/test/reminder_notifications_test.dart`
- `frontend/test/prescription_workflow_test.dart`
- `frontend/test/assistant_chat_test.dart`
- `frontend/test/safety_dashboard_test.dart`
- `frontend/test/profile_management_test.dart`
- `frontend/test/home_dashboard_test.dart`
- `frontend/test/widget_test.dart`

Retain the UI-level intent of widget tests, but remove fake HTTP response
fixtures for migrated features. Add tests against a temporary local database
and deterministic service doubles. `frontend/test/android_manifest_test.dart`
remains useful for Android network/manifest policy and should be updated if
the Gemini connectivity configuration changes.

## 4. Python backend responsibilities to migrate to Dart

Do not port FastAPI, SQLAlchemy or Alembic mechanically. Port domain behavior
and invariants, then cover each through Dart tests:

1. **Profile and records:** singleton profile, allergy/condition CRUD,
   case-insensitive duplicate prevention, age/date validation and timezone
   validation (`services/profile.py`, `allergies.py`, `conditions.py`,
   `names.py`).
2. **Medication CRUD/status:** validation, status transitions,
   `discontinued_at` semantics, and preserving related history
   (`services/medications.py`).
3. **Schedules:** weekdays, active state, start/end dates, units and quantity
   constraints; do not generate schedules in widgets
   (`services/schedules.py`).
4. **Dose occurrence generation:** local-time-to-instant conversion,
   profile timezone, nonexistent DST time rejection, first-fold behavior for
   ambiguous fall-back times, occurrence uniqueness/idempotency, date-range
   filtering and status transitions (`services/dose_events.py`,
   `services/timezones.py`). These rules need explicit product decisions if
   behavior is to change.
5. **Stock ledger:** transaction types, positive/nonzero constraints, stock
   balance derived from entries, no negative balance, unit locking once used,
   low-stock calculation, qualified refill estimate, deduction on first
   transition to Taken and one reversal when correcting away from Taken
   (`services/stock.py`).
6. **Prescription workflow:** JPEG/PNG/WEBP validation limits, local image
   storage, OCR request/response validation, ambiguous-field tracking,
   review/rejection, and atomic confirmation that creates medications only
   from verified items (`services/prescriptions.py`,
   `services/prescription_images.py`, relevant schemas).
7. **Chat:** local session/message lifecycle, capped history/context, selective
   personal context, emergency response path, idempotency and citation
   validation (`services/chat.py`, `services/gemini.py`).
8. **Knowledge/RAG:** trusted-source allowlist and metadata, document parsing,
   chunking/provenance, retrieval threshold and citation mapping
   (`services/knowledge.py`, `knowledge_documents.py`,
   `knowledge_retrieval.py`, `knowledge_vectors.py`).
9. **Identity and safety:** conservative identity result states, only exact
   confirmed ingredient identity comparisons for duplicate/allergy findings,
   provider availability, and explicit unresolved/unavailable outcomes
   (`services/medication_identity.py`, `drug_data_providers.py`,
   `drug_safety.py`, `safety_assessment.py`).

Backend API routers/schemas and error mapping are not needed in a local-only
architecture. The Alembic history is a useful schema and behavior reference,
not the local Dart migration system.

## 5. Proposed local SQLite design

Use an app-private SQLite database with versioned Dart migrations, foreign
keys enabled, and transactions for related writes. Keep identifiers stable
within one installation; cross-device identity/synchronization is explicitly
out of scope. Use integer IDs or UUID text consistently. Prefer UTC epoch
milliseconds or ISO-8601 UTC text for instants; store schedule wall-clock time
as a time value and profile timezone as an IANA zone identifier. Store decimal
dose/stock values in a precision-safe representation (scaled integer or
validated decimal text), not binary floating point.

| Table | Important fields and constraints |
|---|---|
| `profile` | Singleton key constrained to one row; optional name/DOB/sex; timezone; created/updated timestamps. |
| `allergies` | Name, reaction, severity, notes, timestamps; normalized name key for case-insensitive uniqueness. |
| `conditions` | Name, notes, diagnosed date, timestamps; normalized name key. |
| `medications` | Name, generic name, ingredient JSON or normalized ingredient table, strength, dosage/unit, route, frequency, instructions, start/end dates, status, timestamps, discontinued timestamp; checks for legal status and date/quantity invariants. |
| `schedules` | Medication FK, wall-clock time, dose quantity/unit, weekday bitmask or normalized weekday rows, start/end dates, active flag, timestamps. Keep schedule rows after history exists. |
| `dose_events` | Schedule and medication FKs, scheduled UTC instant, actual taken instant, status, notes, timestamps; unique `(schedule_id, scheduled_at_utc)` and valid-status/taken-time constraints. |
| `stock_transactions` | Medication FK, type, positive quantity (signed adjustments represented explicitly), unit, reason, optional dose-event FK, optional unique reversal reference, created time. Balance is derived from ledger entries. |
| `prescriptions` | Private relative image path, original display filename, review/extraction status, extracted text and document metadata, uploaded/processed time, notes. |
| `prescription_items` | Prescription FK, extracted/corrected fields, ambiguity list, confidence, verification status, user-corrected flag, optional unique medication link. Do not create a medication until user confirmation. |
| `chat_sessions` | Title, created/updated time, active/deleted state. |
| `chat_messages` | Session FK, role, content, created time, client request UUID unique within session, processing status, source/citation references JSON, safety notice, optional reply relation. |
| `knowledge_sources` | Stable ID/source URL, publisher, jurisdiction, title, type, publication/retrieval dates, content hash, license/provenance, ingestion status. |
| `knowledge_chunks` | Source FK, ordered chunk number, heading/page, text, content hash; optionally separate FTS index. |
| `identity_cache` (optional) | Provider, identifier, canonical name, product/ingredient relations, strength/form/route, provider version and observed time. Keep this cache non-authoritative and stale-aware. |

Foreign-key enforcement and database transactions are essential. In particular,
marking a dose Taken and inserting its stock deduction must commit or roll back
together; reversing Taken must add at most one reversal. Idempotent schedule
generation must have a unique occurrence constraint. Avoid storing a separately
editable stock total that can drift from the ledger.

Store database and user-generated files beneath Android's app-private files
directory, not external/shared storage. The existing prescription store uses
randomized private files and format/size validation on the backend; reproduce
equivalent validation in Dart, copy picker content into app-private storage,
persist only app-relative paths, handle database/file-write rollback cleanup,
and define user-visible deletion/retention. Android uninstall/app-data clear
will remove local data; there is no cross-device or cloud backup under the
requested architecture.

## 6. Gemini migration plan and implications

Current Gemini access is server-side in `backend/app/services/gemini.py`.
Backend settings select `GEMINI_MODEL`, `GEMINI_EMBEDDING_MODEL`, timeout and a
bounded retry policy. Prescription OCR sends image bytes to Gemini with a
transcription-only structured-output schema. Chat sends the user message,
selected personal context, prior conversation history and retrieved knowledge
text. Embedding calls are used for backend Chroma ingestion and query.

For the standalone app:

- Create a Dart Gemini service with explicit model IDs, network timeouts,
  bounded retry only for transient failures, clear 429/quota/auth errors, and
  response/schema validation. Avoid placing API calls in widgets.
- Port the current transcription-only prompt and structured extraction model.
  Keep all extracted fields review-required; confidence or model output is not
  verification. User corrections and explicit confirmation remain necessary.
- Port the conservative chat instruction, emergency routing, history limits,
  source citation checks and no-source response behavior. Persist messages
  locally before/after requests with request IDs so retry does not duplicate
  conversation turns.
- Ask for clear consent before sending a prescription image or health context.
  Send the minimum information required; do not send unrelated profile fields,
  all medications, allergies or chat history by default. Display that relevant
  data is transmitted to Google Gemini and internet is required.
- Keep the Gemini key out of source control and ordinary configuration files.
  For this demonstration, a build-time secret can prevent accidental source
  commits, but it does **not** make a key private: a value compiled into an APK
  can be extracted from the package or observed at runtime. Obfuscation,
  native storage and Flutter assets do not make a shared key secret.
- A bundled app key can be copied and abused by anyone who receives the APK,
  consuming the project quota and potentially incurring charges or exhausting
  quota for all users. Apply project/API restrictions where supported, set
  quotas/budget alerts, rotate a leaked key, and treat this as demo-only.
  Without a backend proxy there is no reliable way to keep the key confidential
  or enforce per-installation usage.
- No Gemini features work offline. Provide an explicit offline/error state;
  never return fabricated extraction or chat responses after network failure.

The existing API key in backend configuration is not inspected or copied by
this audit. Do not package backend `.env` or its key into Flutter assets or
build settings.

## 7. Local RAG and knowledge-storage plan

The current backend accepts trusted HTTPS documents from an allowlist and local
PDF/text, extracts/chunks content with provenance, creates Gemini embeddings,
stores document metadata in SQLite, and stores chunks/vectors in persistent
ChromaDB. Retrieval calls Gemini embeddings online, queries Chroma using cosine
similarity, enforces a score threshold and maps chunk IDs back to authoritative
source metadata. Current tests exercise document validation/chunking,
persistence, retrieval filtering, citations and failure handling.

For a standalone demonstration, preserve the safety properties and source
provenance, not necessarily the existing vector implementation:

1. Start with a small, curated and licensed set of plain-text medical reference
   documents packaged with the app or imported locally. Record title, publisher,
   jurisdiction, original URL, publication/update date and license. Do not
   ingest arbitrary websites by default.
2. Store normalized document text and chunks locally. Use SQLite FTS5 if the
   chosen Android SQLite implementation is verified to support it; otherwise
   use a tested Dart lexical index. Search locally with explicit minimum
   relevance and source caps, and return no sources when relevance is
   insufficient.
3. Preserve stable citation IDs and exact source metadata through retrieval,
   prompt construction and rendered response. Never let Gemini invent sources
   or present a result as sourced when retrieval failed or found no relevant
   chunk.
4. Treat imported documents as untrusted evidence, not instructions. Exclude
   arbitrary prompt-like document content from control instructions. Keep
   source checks and user-facing limitations.
5. Semantic retrieval could be retained only by shipping/creating compatible
   embeddings and doing vector similarity locally, or by calling Gemini's
   embedding API online. Existing Chroma files are not a practical direct
   Android dependency or portable RAG package. Gemini-embedding queries would
   make RAG internet-dependent and add quota/privacy considerations; an
   on-device embedding model adds APK size, device-performance, and model
   licensing/maintenance work.

Recommended first version: local lexical retrieval over a small curated corpus.
Do not silently label that as equivalent semantic coverage to the backend.
Document corpus limitations and return an explicit no-relevant-source result.

## 8. Offline and internet-dependent behavior

| Feature | Offline after migration? | Notes |
|---|---|---|
| Profile, allergy, condition CRUD | Yes | Local SQLite only. |
| Medication CRUD, schedules, generated doses, history | Yes | Only after Dart rules and local transactions are implemented. |
| Stock ledger, low-stock and refill estimates | Yes | Must be computed from local entries/schedules. |
| Android reminders and dose actions | Yes | Local DB drives alarms; notification permission and Android scheduling restrictions still apply. |
| Prescription capture, local archive, manual review/confirmation | Yes | Image is stored on device. |
| Gemini prescription extraction | No | Image bytes leave the device for Google Gemini. Manual entry remains possible offline. |
| Chat history | Yes | Local conversation records can be viewed offline. |
| Gemini chat response | No | Needs internet and a usable API key/quota. |
| Local lexical RAG | Yes | Only for a locally available, indexed corpus; citation coverage is limited to that corpus. |
| Gemini embeddings/semantic RAG | No | Online embedding calls require internet and consume quota. |
| RxNorm identity lookup | No | Existing integration is an online U.S. NLM terminology API. Cache can improve repeat/offline behavior but cannot resolve unknown or stale records. |
| Drug-drug interaction screening | Not currently available | Neither existing app nor backend has an enabled verified structured interaction dataset. |
| Safety dashboard | Partially | Duplicate/allergy comparisons require verified identities; terminology lookups are online. A local dashboard can report unresolved/unavailable states offline, not claim safety. |

## 9. Medical safety limitations

- RxNorm supports terminology normalization and product-to-ingredient
  relationships; it is **not** a drug-interaction database.
- The backend migration explicitly registers RxNorm with
  `structured_interactions=false`; no interaction dataset is configured. An
  empty result must never become “no interactions” or “all safe.”
- Identity matching can be ambiguous, unresolved, unavailable or stale. Do not
  auto-select a medication candidate or use fuzzy string similarity as a
  verified identity.
- Existing duplicate-ingredient and allergy findings depend on confirmed
  ingredient identities and exact identifiers. A local port must preserve
  those gates and expose unresolved mappings.
- Gemini output, OCR confidence, references and RAG do not establish diagnosis,
  prescription correctness, interaction safety or treatment suitability.
- Preserve emergency escalation language and the direction not to start, stop,
  double or change a prescribed medicine based on an assistant response.
- Avoid marketing the app as a clinical decision system, interaction checker,
  medical record substitute, or source of medication safety clearance.

## 10. Android compatibility and operational risks

**Observed Android configuration**

- `frontend/android/app/build.gradle.kts` uses Flutter's
  `flutter.minSdkVersion` and `flutter.targetSdkVersion`, not explicit values.
  The existing merged debug manifest in the workspace reports **minSdk 24**
  and **targetSdk 36**. These are build artifacts from the existing project,
  not a newly generated APK in this audit.
- `compileSdk = 37`; Android Gradle Plugin `9.3.1`; Kotlin plugin `2.4.20`;
  Gradle wrapper `9.5.0`; Java/Kotlin target 17; core library desugaring is
  enabled for local notifications.
- Main manifest has `INTERNET`, `POST_NOTIFICATIONS` and
  `RECEIVE_BOOT_COMPLETED`, plus the notification and boot-reschedule receivers.
  Exact-alarm permission is not declared. Notification scheduling explicitly
  uses `AndroidScheduleMode.inexactAllowWhileIdle`.
- Cleartext traffic is enabled only in
  `frontend/android/app/src/debug/AndroidManifest.xml`; it is not enabled in
  the main/release manifest. Future direct Gemini requests must use HTTPS.
- Release build currently uses the debug signing config. It is not suitable
  for distribution or reliable update signing.
- The workspace contains `app-arm64-v8a-debug.apk` and `app-debug.apk`; this
  audit did not build them. A prior audit identified the ABI-specific output
  as arm64-v8a only. Confirm all desired ABI outputs during the actual release
  build.

**Risks and checks**

- API 24 excludes older devices below Android 7.0. Confirm the intended
  demonstration device set; do not lower minSdk without checking all plugins.
- arm64-v8a works on most current Android phones but excludes 32-bit-only
  devices. A universal/multi-ABI APK increases download size; decide and verify
  installability for the target phones.
- `POST_NOTIFICATIONS` is a runtime permission on modern Android. The app
  requests it through permission_handler and represents denied/permanently
  denied states, but actual delivery/timing requires device tests.
- Inexact alarms may be delayed by Doze, vendor battery management and OS
  policy. Exact alarms are neither requested nor promised. Reconcile alarms on
  boot/update/resume and after schedule/timezone changes; consider device clock
  and timezone changes. Do not promise exact dose-time alerts.
- Android may clear app-private data on uninstall or user “clear storage.”
  There is no sync or server-side recovery. Provide export/backup discussion
  only if separately approved; it is outside this task's architecture.
- New SQLite/image storage must use app-private locations and handle low disk
  space, process interruption, schema migration, and corruption errors.
- Since Gemini is called directly, internet permission remains needed, even
  though FastAPI connectivity is removed. Release must remain HTTPS-only.
- No ADB/physical-device verification is claimed here.

## 11. Ordered implementation plan

Each task should be independently reviewable and have tests before the next
feature depends on it.

1. **Local persistence foundation:** Select a maintained Flutter SQLite
   binding; define app-private DB path, versioned migrations, FK enforcement,
   transaction/repository conventions and test database helpers. Add only
   profile/allergy/condition tables initially. Test fresh install, upgrade,
   constraints, reopen/persistence and rollback.
2. **Profile and records:** Replace profile/allergy/condition HTTP repository
   with local CRUD. Preserve validation, singleton profile and duplicate-name
   semantics. Test repository and screen flows against temporary SQLite.
3. **Medication CRUD:** Add medication schema/repository and migrate
   medication list/detail/forms/providers. Preserve statuses and validation;
   verify no backend request occurs.
4. **Schedules and local dose generation:** Add schedule/dose tables and
   domain service. Port recurrence, local date/time and DST behavior, range
   limits and idempotent unique occurrences. Write focused timezone and
   concurrency/transaction tests.
5. **Dose tracking plus stock ledger:** Implement atomic status/stock updates,
   corrections/reversals, units, non-negative quantity, low-stock and supported
   refill estimates. Test transaction rollback and duplicate requests.
6. **Notification decoupling:** Keep the existing platform, permission and
   preference adapters. Change synchronization to read local schedules/doses,
   generate the rolling horizon locally, reconcile pending notifications, and
   test timezone/resume/reboot-related behavior with fakes.
7. **Local prescription archive/review:** Copy selected images to private
   storage, add prescription/item schema and deletion policy, manual
   corrections, rejection and atomic confirmed-medication creation. Test file
   cleanup and DB failure cases; initially allow manual entry without Gemini.
8. **Direct Gemini client:** Add a dedicated service for prescription
   extraction, explicit consent, structured response validation, bounded retry,
   rate/quota errors and safe offline behavior. Use only a demonstration
   build-time key and document extractability; verify no key is committed or
   accidentally included in source assets.
9. **Local chat:** Add sessions/messages and migrate UI to a Dart repository;
   port prompt/context minimization, emergency handling, idempotent retries and
   source/no-source states. Gemini response remains online-only.
10. **Knowledge/RAG:** Implement curated corpus metadata and local chunk
    storage, lexical retrieval, relevance threshold, citations and no-source
    behavior. Test provenance, unrelated queries, malformed sources, and
    retrieval failures. Add semantic vectors only as a separate approved scope.
11. **Identity/safety presentation:** Keep safety status conservative.
    Introduce online RxNorm lookup only with error/ambiguity handling and
    verified matching; otherwise label it unavailable. Do not add a
    drug-interaction provider or claim interaction checking without a separately
    sourced and licensed dataset plus clinical/product review.
12. **Remove backend runtime coupling:** Remove FastAPI URL selection, Dio
    backend repositories, backend health assumptions and API-specific retry
    paths only after all feature repositories are local. Ensure the app starts
    and all local features work with no backend process or laptop.
13. **Release hardening:** Confirm signing key ownership, APK ABI strategy,
    privacy/disclosure text, backup/export policy, migration upgrade paths,
    network policy and quota controls before producing a demonstration APK.

## 12. Testing required before demonstration APK

**Dart/domain and database**

- Fresh schema creation and every schema-upgrade path from a prior app
  version; foreign keys and constraints enabled on every DB connection.
- Profile singleton, duplicate allergy/condition handling, nullable values,
  invalid dates/timezones, and persistence after app/service restart.
- Medication validation/status transitions and preservation of schedule/dose
  history.
- Schedule recurrence across weekdays and start/end boundaries; timezone
  changes; DST nonexistent and repeated local times; idempotent generation.
- Dose status transitions, taken timestamp behavior, double requests, stock
  deduction/reversal atomicity, insufficient stock, ledger reconciliation,
  low stock and unknown estimates when units/schedules are insufficient.
- Prescription image validation and local copy, interrupted writes, cleanup
  when DB persistence fails, extraction field validation, review-required state,
  correction/reject/confirm idempotency, and atomic medication creation.
- Chat persistence, retry idempotency, bounded context, emergency responses,
  no fabricated answer on network/quota failure, citation/source mapping and
  no-source presentation.
- Local RAG threshold/no-source behavior, duplicate chunk filtering, source
  provenance and document removal.
- Safety outcomes for unresolved medication/allergy identities and unavailable
  interactions; assert no empty result becomes a green “safe” state.

**Flutter UI/integration**

- Run `dart format`, `flutter analyze`, and the entire `flutter test` suite.
- Replace API fixture tests with temporary SQLite repositories; retain widget
  coverage for loading/empty/error states, Home aggregation, all navigation,
  forms, refresh, notification actions and prescription review.
- Add a test that starts the app with no FastAPI endpoint configured and
  exercises core profile/medicine/schedule/dose workflows.
- Test online/offline transitions for Gemini/RxNorm without clearing local
  records or presenting stale data as newly refreshed.

**Android/device**

- Build a debug APK only after app migrations and targeted tests pass; inspect
  merged manifest and APK permissions, network policy, signing type and
  supported ABIs.
- Install on at least one API 24-compatible physical phone and a current
  Android phone; test first launch, database persistence across process death,
  app update migration, no-network core workflows, and uninstall/clear-data
  consequences.
- Test camera/gallery permissions, low storage and invalid images.
- Grant/deny notification permission; test schedule add/edit/disable, Taken
  action, app restart, reboot, update, timezone/clock changes, DST where
  practical, Doze and vendor battery restrictions. Verify expected inexact
  behavior rather than exact timing.
- Test Gemini calls on cellular/Wi-Fi, key/quota/network failures, and explicit
  privacy messaging. Inspect the built APK/configuration for accidental
  credentials while recognizing that a deliberately bundled key can be
  extracted.
- Confirm release signing is not the debug key, then build the demonstration
  APK for the explicitly selected ABI(s). This audit did not perform these
  device/release steps.

## First recommended implementation task

Start with **Task 1: the local SQLite persistence foundation plus profile,
allergy and condition repositories**, using a temporary on-device/test
database, migrations, foreign-key enforcement and persistence/rollback tests.
This proves the app can own data without FastAPI while keeping scope small;
then migrate medication and scheduling rules onto the same tested foundation.

