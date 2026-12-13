# MediMate AI Functional Audit

## Scope and method

This is a source-and-test audit of the Flutter application in `frontend/`. No application implementation, UI, database schema, OCR/Gemini logic, or APK was changed or rebuilt. Findings are labeled **Confirmed** when the behavior follows directly from code or a reproducible test; **Suspected** when the code path is clear but the impact depends on intended policy or runtime conditions; and **Unverified** where physical-device or live-service evidence is required.

## 1. Executive summary

MediMate is a standalone Flutter application with local SQLite records, Riverpod state management, GoRouter navigation, local notifications, and optional calls to Gemini and RxNorm. Basic repositories and many user flows have focused tests. Important reliability gaps remain:

- The assistant has no path to read personal records, so it cannot answer from actual medication, allergy, condition, schedule, or dose history.
- Dose-event generation is coupled to notification enablement/permission; with reminders off or denied, schedules do not automatically become today’s doses.
- Schedule changes and deactivation cancel stale notifications, but leave existing future dose rows marked `scheduled`.
- A recurring schedule at a nonexistent DST wall time aborts the entire dose-generation transaction.
- “Taken” dose recording can be rejected when stock is unknown, insufficient, or uses a different unit.
- The safety assessment is not invalidated after several medication edits/status changes and can display stale results.
- Android reminders use inexact alarms, and the 450-alarm cap has no background refill mechanism. Actual delivery, restart behavior, and OEM battery effects were not tested on a device.
- The Gemini key is supplied as a Flutter build-time constant and therefore is present in the distributable client; it must not be treated as a server secret.

**Verification:** `dart format --output=none --set-exit-if-changed .` reported 96 files formatted and 0 changed; `flutter analyze` reported no issues; `flutter test` passed all 181 tests. These are local automated checks, not proof of live network behavior or physical-device notification delivery.

## 2. Overall application architecture

`frontend/lib/main.dart` starts the app under `ProviderScope`; `frontend/lib/app.dart` builds `MaterialApp.router`, initializes reminder notifications after the first frame, handles notification taps, and refreshes reminders on app resume and locale changes. `frontend/lib/core/routing/app_router.dart` defines five primary destinations—Home, Medicines, Assistant, Safety, and Profile—plus medicine/schedule/history, reminder/settings, and prescription scan/review routes.

The principal data path is:

```text
Flutter screens -> Riverpod providers -> feature repositories -> local SQLite
                                      -> Gemini (chat and prescription OCR)
                                      -> RxNorm (optional identity terminology lookup)
                                      -> Android local-notification plugin
```

`frontend/lib/core/database/app_database.dart` opens `medimate_ai.db` through `sqflite`, enables SQLite foreign keys, and applies schema versions 1–10. The schema contains profile, allergies, conditions, medications, schedules, dose events, stock transactions, prescriptions/items, chat sessions/messages, knowledge documents/chunks, identity resolutions, and RxNorm cache. No cloud application backend is involved in these data flows.

Core profile, medication, schedule, stock, prescription, chat-history, and knowledge records are local. Gemini chat/OCR and RxNorm identity lookup require network access. The principal screens and secondary destinations are present in the router; widget tests verify primary navigation and several feature journeys.

## 3. AI assistant findings

### A1 — Personal medical context is not connected to chat

- **Severity:** High
- **Confidence:** Confirmed
- **Affected feature:** Assistant / personal medication context
- **Files and functions:** `frontend/lib/features/assistant/presentation/assistant_screen.dart::_send`; `frontend/lib/features/assistant/data/chat_repository.dart::send`, `_beginMessage`, `_history`; `frontend/lib/features/assistant/data/gemini_chat_service.dart::generateResponse`
- **Root cause and evidence:** `_send` sends the typed message to `ChatRepository.send`. The repository loads only the current conversation history and optional `KnowledgeRepository.retrieve` results. It does not query `ProfileRepository`, `MedicationRepository`, `ScheduleRepository`, or `DoseEventRepository`. `generateResponse` sends the current message, prior chat messages, and optional reference excerpts. Its system instruction explicitly says not to imply access to local profile, medications, or allergies. `test/gemini_chat_service_test.dart` deliberately verifies that bounded chat history is sent directly to Gemini “without local context.”
- **Expected behavior:** Questions about recorded medicines, allergies, conditions, today’s doses, and medication history should answer from current local records, while distinguishing an empty record from unavailable data.
- **Recommended correction:** Add a narrowly scoped local context-preparation step based on the user’s question. Include only relevant fields and a clear “not recorded” versus “could not load” state. Require informed opt-in before transmitting personal health context; do not send the full database. Retain the current conservative medical-response rules.
- **Verification:** Add repository/context tests for each expected personal question, changed/deleted records, empty versus unavailable records, minimized payloads, and consent refusal. Inspect the final Gemini request body in tests to ensure unrelated data is absent.

### A2 — Exact information sent to Gemini and consent

- **Severity:** Medium
- **Confidence:** Confirmed
- **Affected feature:** Assistant privacy
- **Files and functions:** `frontend/lib/features/assistant/data/chat_repository.dart::_history`, `send`; `frontend/lib/features/assistant/data/gemini_chat_service.dart::generateResponse`, `_messageWithKnowledgeContext`; `frontend/lib/features/assistant/presentation/assistant_screen.dart` privacy notice
- **Root cause and evidence:** Non-emergency chat sends the user’s current text and up to 20 prior messages, bounded to 12,000 history characters. If local retrieval runs, up to five selected document chunks are included, with combined reference context capped at 12,000 characters; source names, metadata, optional URLs, and excerpt text are included. No full local medical database is automatically sent. The UI discloses that non-emergency messages go to Gemini, saved medicine/profile/allergy records stay on-device, and relevant document excerpts may be shared. Emergency keyword responses return locally without a Gemini request.
- **Expected behavior:** Users should understand and affirm the relevant data transfer before a request containing medical information leaves the device, especially before future personal-context integration.
- **Recommended correction:** Preserve the existing disclosure, add explicit first-use or per-feature consent and a setting to disable sharing, and identify which data categories are included. Do not claim that a message is private merely because the app’s records remain local.
- **Verification:** Widget-test consent acceptance/refusal and confirm via a captured request that refusal prevents network calls and that only approved context is included.

### A3 — Gemini API key is bundled in the client

- **Severity:** High
- **Confidence:** Confirmed
- **Affected feature:** Gemini chat and prescription OCR credential protection
- **Files and functions:** `frontend/lib/core/config/gemini_config.dart::GeminiConfig.apiKey`; `frontend/lib/features/assistant/data/gemini_chat_service.dart::generateResponse`; `frontend/lib/features/prescriptions/data/prescription_ocr_service.dart::extract`
- **Root cause and evidence:** The key is read with `String.fromEnvironment('GEMINI_API_KEY')`, so it is supplied at build time to a Flutter client. The chat service sends it as a URL query parameter; OCR sends it in the `x-goog-api-key` header. Any key embedded in an APK can be extracted by its recipient. This review did not inspect or disclose the configured key value.
- **Expected behavior:** A distributed mobile application should not rely on an embedded API key remaining secret.
- **Recommended correction:** Treat the present key as exposed to APK users; restrict it by API/service and quota, rotate it if necessary, and move privileged Gemini access behind a controlled backend or an equivalent short-lived credential design. Do not place the key in logs or responses.
- **Verification:** Inspect a release artifact using a secret-scanning check without printing the key; verify the replacement architecture does not package a reusable privileged secret and that quota restrictions are effective.

### A4 — Local knowledge retrieval is lexical, not semantic

- **Severity:** Medium
- **Confidence:** Confirmed
- **Affected feature:** Local knowledge base / RAG
- **Files and functions:** `frontend/lib/features/knowledge/data/knowledge_repository.dart::retrieve`, `shouldRetrieveMedicalKnowledge`
- **Root cause and evidence:** Import accepts UTF-8 `.txt`, `.md`, and `.markdown`; retrieval uses a regex gate, token matching, and BM25-style ranking over all local chunks. It returns at most five chunks and caps the prompt context. It does not use embeddings or semantic similarity. The retrieved, user-imported excerpts are explicitly treated as unverified, untrusted evidence by the Gemini prompt and UI.
- **Expected behavior:** Users should not assume paraphrases or follow-up questions are semantically retrieved or that imported material is authoritative.
- **Recommended correction:** Keep the limitation visible; evaluate retrieval against representative paraphrases and follow-ups before describing the feature as semantic RAG. If semantic retrieval is later added, preserve provenance and the unverified-source warning.
- **Verification:** Test paraphrases, short follow-ups that depend on earlier chat context, unrelated queries, and source citation consistency. Profile retrieval latency with a realistic large local document set.

## 4. Medication reminder and dose lifecycle findings

### R1 — Dose generation depends on notification state

- **Severity:** High
- **Confidence:** Confirmed
- **Affected feature:** Today's schedule, dose tracking, reminders
- **Files and functions:** `frontend/lib/features/reminders/providers.dart::synchronize`, `onLocalDataChanged`; `frontend/lib/features/reminders/data/reminder_notifications.dart::synchronize`; `frontend/lib/features/home/providers.dart::todayDosesProvider`; `frontend/lib/features/home/data/dose_event_repository.dart::today`, `generate`
- **Root cause and evidence:** `ReminderNotificationService.synchronize` returns before calling `DoseEventRepository.generate` when reminders are disabled or notification permission is denied. `ReminderNotificationController.onLocalDataChanged` does nothing when its `enabled` state is false. Home’s `todayDosesProvider` only reads existing dose rows; it does not generate them. Dose generation is therefore reached through reminder synchronization or the manual “Generate today’s doses” action in Reminders.
- **Expected behavior:** A saved medication schedule should produce dose events for adherence tracking regardless of whether the user allows notifications.
- **Recommended correction:** Separate schedule-to-dose generation/reconciliation from notification permission and preference handling. Treat notification scheduling as an optional consumer of already-generated dose events.
- **Verification:** Create a schedule with reminders disabled and with notification permission denied; verify today’s dose rows and home counts still appear while no Android notifications are scheduled.

### R2 — Schedule changes leave stale future dose events

- **Severity:** High
- **Confidence:** Confirmed
- **Affected feature:** Schedule editing, dose history, home dashboard, reminders
- **Files and functions:** `frontend/lib/features/medications/data/schedule_repository.dart::update`, `setActive`; `frontend/lib/features/home/data/dose_event_repository.dart::generate`, `list`, `_eventSelect`; `frontend/lib/features/reminders/data/reminder_notifications.dart::synchronize`, `_matchesCurrentSchedule`
- **Root cause and evidence:** Dose generation is additive and unique per schedule/instant. Updating or deactivating a schedule does not update existing future `dose_events`. Reminder synchronization filters old events against the current schedule and cancels their Android notifications, but `DoseEventRepository.list` still joins and returns those stale rows as `scheduled`; Home and dose history consume that repository.
- **Expected behavior:** Editing or disabling a schedule should not leave obsolete future doses presented as upcoming or pending, while completed/past history remains intact.
- **Recommended correction:** Reconcile obsolete future `scheduled` events when schedules change, or filter/represent them explicitly as cancelled without altering completed history. Use one consistent reconciliation rule for dashboard and notification scheduling.
- **Verification:** Generate events, change the time/weekday or deactivate the schedule, then assert old future events are absent or cancelled in home/history and their notifications are cancelled; assert taken/skipped/missed history is preserved.

### R3 — A DST-gap occurrence rolls back the entire generation window

- **Severity:** High
- **Confidence:** Confirmed
- **Affected feature:** Dose generation and all reminders in a synchronization batch
- **Files and functions:** `frontend/lib/features/medications/data/schedule_recurrence_service.dart::localWallTimeToUtc`; `frontend/lib/features/home/data/dose_event_repository.dart::generate`; `frontend/test/dose_event_repository_test.dart` test “rejects nonexistent DST wall times and rolls back the full range”
- **Root cause and evidence:** A local wall time that does not exist during a daylight-saving transition throws `ScheduleRepositoryException`. Generation is performed in one transaction across all schedules/dates, so that single occurrence rolls back every event in the requested range. Reminder synchronization propagates the failure and reports a failed sync.
- **Expected behavior:** The app should apply an explicit, user-understandable policy to a nonexistent occurrence without silently losing unrelated medication events in the same window.
- **Recommended correction:** Choose and document a safe policy for the affected dose (for example, surface the conflict for schedule correction or skip only that occurrence), while isolating it from other schedules’ generation. Do not silently shift a medically important dose time.
- **Verification:** Retain a spring-forward schedule at the gap time alongside another valid schedule; verify the conflict is surfaced and valid events/notifications still reconcile according to the chosen policy.

### R4 — Past scheduled doses are not automatically reconciled to “missed”

- **Severity:** Medium
- **Confidence:** Confirmed
- **Affected feature:** Dose tracking and adherence dashboard
- **Files and functions:** `frontend/lib/features/home/data/dose_event_repository.dart::generate`, `updateStatus`, `today`; `frontend/lib/features/home/data/home_repository.dart::missedDoseCount`, `pendingDoseCount`
- **Root cause and evidence:** `missed` is a supported status, but repository code only generates rows as `scheduled` and changes status when `updateStatus` is explicitly called. No overdue-dose reconciliation function was found. `HomeOverview.pendingDoseCount` counts every `scheduled` dose, including a dose whose scheduled time has passed; `nextUpcomingDose` excludes past times but does not change their status.
- **Expected behavior:** Overdue unconfirmed doses should be consistently distinguished from future doses, with a medically appropriate policy that does not falsely assert whether the patient took the dose.
- **Recommended correction:** Add an explicit reconciliation rule and UI semantics—e.g. mark as missed only after an agreed grace period and allow correction—rather than inferring the patient’s actual behavior.
- **Verification:** With a controlled clock, test doses just before/after due time, grace-period boundary, app restart, and user correction. Ensure stock is not deducted for missed doses.

### R5 — “Taken” can be blocked by stock configuration or balance

- **Severity:** Medium
- **Confidence:** Confirmed
- **Affected feature:** Dose tracking / stock management
- **Files and functions:** `frontend/lib/features/home/data/dose_event_repository.dart::updateStatus`; `frontend/lib/features/medications/data/stock_repository.dart::applyTakenDose`; `frontend/test/dose_tracking_repository_test.dart` test “insufficient stock leaves status and ledger unchanged”
- **Root cause and evidence:** Marking a dose `taken` calls `applyTakenDose` inside the same transaction. That operation throws if no stock unit is configured, stock is insufficient, or units do not match; the transaction then leaves the dose status `scheduled`. This preserves ledger consistency but makes the adherence record depend on inventory completeness.
- **Expected behavior:** A user should be able to record what they actually did even if their stock count is unknown or inaccurate; the app must not imply a dose was not taken because inventory data is incomplete.
- **Recommended correction:** Decouple the adherence event from optional stock accounting. If a deduction cannot be applied, report it separately and offer a deliberate stock correction/override without fabricating inventory.
- **Verification:** Mark a dose taken with unknown, insufficient, and mismatched stock; verify adherence can be saved, any unapplied deduction is visible, and successful deductions remain idempotent and auditable.

### R6 — Alarm coverage is inexact, capped, and not refilled in the background

- **Severity:** High (conditional on timing needs or more than 450 pending doses)
- **Confidence:** Confirmed code limitation; physical delivery **Unverified**
- **Affected feature:** Android reminder delivery
- **Files and functions:** `frontend/lib/features/reminders/data/reminder_notifications.dart::FlutterReminderNotificationPlatform.scheduleDose`, `ReminderNotificationService.synchronize`; `frontend/lib/features/reminders/providers.dart::initialize`, `refreshAfterResume`, `onLocalDataChanged`; `frontend/android/app/src/main/AndroidManifest.xml`
- **Root cause and evidence:** Notifications use `AndroidScheduleMode.inexactAllowWhileIdle`, which Android may delay; the controller already tells the user that inexact alarms may be delayed. Synchronization schedules only the earliest 450 of valid future dose events and reports the rest as deferred. Calls to synchronize occur on startup/resume and local changes; no background worker/job refills deferred events as scheduled notifications expire. Events beyond the 30-day horizon also require a later sync. The manifest declares `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`, the plugin scheduled receiver, and boot receiver; these declarations do not verify delivery.
- **Expected behavior:** The user should know when reminders can be delayed or deferred, and deferred/long-horizon events should be replenished reliably without relying on frequent manual app openings.
- **Recommended correction:** Decide whether clinically important reminders require exact-alarm capability and implement the current Android permission/policy flow only if appropriate. Otherwise retain clear inexact timing warnings. Design a supported refill strategy for cap/horizon limits and show persistent deferred counts.
- **Verification:** On physical Android devices, test denied/granted notification permission, app swiped away, force-stop, reboot, battery saver/OEM restrictions, time/timezone changes, alarm delivery variance, and >450 pending doses. Unit tests currently validate cap selection and fake-platform scheduling only.

### Reminder controls that are present

Permission status/request, settings navigation, private notification wording, stable dose-event IDs, duplicate avoidance, cancellation of stale notification requests, startup/resume synchronization, timezone conversion, and DST ambiguity behavior have code/tests. Android boot receiver declarations are present. None of these proves notification delivery on the connected OPPO device; no dose reminder was deliberately scheduled and observed during this audit.

## 5. Medication safety dashboard findings

### S1 — Medication changes can leave the safety assessment stale

- **Severity:** High
- **Confidence:** Confirmed
- **Affected feature:** Safety dashboard and home safety summary
- **Files and functions:** `frontend/lib/features/medications/data/management_refresh.dart::refreshLocalMedicationViews`, `refreshMedicationViews`; `frontend/lib/features/medications/presentation/medication_form_screen.dart` save flow; `frontend/lib/features/medications/presentation/medication_detail_screen.dart` status flow; `frontend/lib/features/safety/providers.dart::safetyAssessmentProvider`
- **Root cause and evidence:** `refreshLocalMedicationViews` invalidates medication/home/dose providers but not `safetyAssessmentProvider`. Medication creation/edit and status changes use this helper. The safety provider is a cached `FutureProvider`, so home or safety can continue showing its prior assessment until a manual refresh or another explicit invalidation. The separate helper that invalidates safety is not used by these medication mutation paths.
- **Expected behavior:** Changing a medicine’s status or identity-relevant details should immediately refresh safety findings/counts.
- **Recommended correction:** Invalidate the safety assessment for medication mutations that affect active status, name, strength, dosage form, route, or identity; retain narrower invalidation for unrelated stock-only changes.
- **Verification:** Load safety results, edit strength/name and change active status, then assert the home and safety screens stop showing old findings and display a new assessment timestamp/result.

### S2 — Assessment status can claim “partially completed” when no check ran

- **Severity:** Medium
- **Confidence:** Confirmed
- **Affected feature:** Safety result status
- **Files and functions:** `frontend/lib/features/safety/data/safety_repository.dart::assessment`; `frontend/lib/features/safety/presentation/safety_screen.dart` assessment status pill
- **Root cause and evidence:** When any active medication exists, `assessmentStatus` is unconditionally set to `partially_completed`, even if all medication identities are unresolved and identity, duplicate, and allergy checks are all `unavailable`. The dashboard displays this status pill.
- **Expected behavior:** The top-level status should agree with check-level availability and not imply that a partial assessment was performed when none was.
- **Recommended correction:** Derive the overall status from actual performed/partial/unavailable checks and distinguish “no check could be performed” from “partially assessed.”
- **Verification:** Test an active medication with no identity, a partially resolved set, all checks available, and no active medications; assert top-level status matches check results.

### S3 — Allergy matching is exact-name-only

- **Severity:** Medium
- **Confidence:** Confirmed
- **Affected feature:** Allergy conflict detection
- **Files and functions:** `frontend/lib/features/safety/data/safety_repository.dart::assessment`, `_normalizeName`
- **Root cause and evidence:** The code strips punctuation/case and compares recorded allergy text for exact equality to canonical RxNorm ingredient names. It does not resolve allergy terms, synonyms, salts, or cross-reactivity. Nonmatches are reported as unresolved/not attempted, not as confirmed absence.
- **Expected behavior:** Users should not interpret no exact-name finding as proof that an allergy is irrelevant to a medicine.
- **Recommended correction:** Keep the current “possible match” wording and unresolved mapping status; clearly explain exact-name limitations. Add independently sourced allergy-term mapping only with reviewed provenance and conservative matching.
- **Verification:** Test exact spelling, brand/synonym, salt, combination product, and unresolved allergy terms; verify only exact name hits are presented as possible, never confirmed, and all other cases remain visibly unresolved.

### S4 — Active status is used without checking medication date bounds

- **Severity:** Medium
- **Confidence:** Suspected impact; selection rule confirmed
- **Affected feature:** Current-medication safety assessment
- **Files and functions:** `frontend/lib/features/safety/data/safety_repository.dart::assessment`; medication date fields in `frontend/lib/core/database/app_database.dart` schema V2
- **Root cause and evidence:** The assessment query filters `medications.status = 'active'` but does not compare `start_date` or `end_date` with the profile-local date. Medication records store both dates. Whether an active record outside those bounds should count as current is not documented by the code.
- **Expected behavior:** Safety checks should use a clearly defined current-medication rule that accounts for date bounds or explicitly explain why status alone controls.
- **Recommended correction:** Define the rule with the product owner/clinical reviewer and use it consistently across safety, home, dose generation, and medication lists. Do not silently infer that a future/expired prescription is currently taken.
- **Verification:** Add controlled-date tests for future start, end date today, expired date, and timezone boundaries after the rule is agreed.

### Safety capabilities and limits

`SafetyRepository.assessment` reads active medications, allergies, and saved identity resolutions. It excludes paused/completed/discontinued medication statuses, accepts only current saved RxNorm identities matching the recorded name/strength/form/route, and compares duplicate ingredients by exact RxNorm ingredient identifier. Allergy hits are explicitly labeled possible exact-name matches. The dashboard explicitly says the review is not medical clearance and that missing interaction data is not proof of safety.

There is **no verified drug–drug interaction dataset**. The app correctly reports interaction checking as unavailable; it cannot establish that combinations are safe. Medication identity resolution is user-triggered and network-dependent, so unresolved records do not receive ingredient-based comparison. The `conditions` table is not used by these checks.

## 6. Other feature findings

### Feature status at audit time

| Feature | Status | Evidence / qualification |
|---|---|---|
| Startup and navigation | Connected; local widget-tested | Five primary destinations and supporting routes are registered. |
| Profile, allergies, conditions | Local CRUD implemented and tested | Records are not sent automatically; conditions are not inputs to current safety checks. |
| Medication CRUD/search/status | Connected and locally tested | Medication history is preserved instead of permanently deleting records. |
| Schedules and dose tracking | Partially functional | Core recurrence/status persistence is tested; generation coupling, stale rows, missed-dose reconciliation, and stock gating are R1–R5. |
| Stock and refill | Local ledger implemented and tested | Transaction consistency is tested; inventory can block an adherence action (R5). |
| Reminders | Partially functional; device delivery unverified | Permission, synchronization, cap, payload, and cancellation logic have fake-platform tests; exact Android delivery is not established (R6). |
| Prescription storage/review/confirmation | Local workflow implemented and tested | Image OCR requires network/Gemini; scan discloses transfer; no live OCR/device run was performed. |
| AI assistant/history | History and retries connected; personal records not connected | The UI and chat repository work locally, but no medical-record context path exists (A1). |
| Local knowledge base | Connected, lexical retrieval | Text/Markdown import, provenance, ranking, and citations are implemented; retrieval is not semantic and selected excerpts may leave the device (A2/A4). |
| Medication identity lookup | Connected, optional, network-dependent | User-triggered RxNorm lookups and local cache/snapshots exist; this is terminology matching, not safety or interaction checking. |
| Safety dashboard | Partially functional | Local identity/allergy/duplicate checks and unavailable-interaction state are explicit; stale-provider invalidation and other limits are S1–S4. |
| Local persistence/migrations | Implemented; selected upgrades tested | SQLite foreign keys, schema versions 1–10, and reopen persistence are covered in selected test paths; not every upgrade history was exercised. |

### Profile, allergies, and conditions

`ProfileRepository` and the profile UI support local profile, allergy, and condition create/read/update/delete flows, validation, and timezone handling. Repository/widget tests exercise these flows. Allergy mutations invalidate safety; condition mutations do not, which is currently consistent with the safety repository not using condition records. No diagnosis or inferred condition is produced.

### Medication, schedules, and dose history

Medication records support active/paused/completed/discontinued states, search by name/generic name, detail/edit, and preserve-history behavior rather than permanent deletion. Schedule recurrence is stored as weekday bits and local wall time; dose events are persisted as UTC instants. `ScheduleRecurrenceService` tests cover weekday boundaries, IANA timezone conversion, DST gap rejection, and first-fold behavior for ambiguous DST times. The schedule reconciliation gaps are detailed in R1–R4.

### Stock and refill

`StockRepository` maintains a transaction ledger, calculates balances and low-stock status, estimates consumption from active schedules, and ties dose deductions/reversals to dose events. Tests cover idempotency, concurrent repeated `Taken`, transactional rollback, and persistence. The principal functional coupling is R5: inventory state can prevent recording a taken dose.

### Prescription scanning and OCR

`PrescriptionImageStorage` stores original images under the app database directory; `PrescriptionScanScreen._saveAndExtract` saves the image locally and sends it to `PrescriptionOcrService.extract`. The scan UI explicitly says the image is sent to Gemini and requires internet. OCR is structured transcription only; fields are marked unverified, review/edit is retained, and `PrescriptionRepository.confirm` refuses confirmation until items are reviewed and at least one is verified. Confirmed records and schedules are created transactionally. This audit did not change or live-test OCR/Gemini extraction.

### Chat history

`ChatRepository` persists sessions/messages locally, bounds prompt history, uses request IDs for safe retries, and supports rename/delete/clear. The UI includes history loading, retry, and confirmations for destructive history actions. Personal record queries are absent (A1).

### Local knowledge base

`KnowledgeRepository` imports local UTF-8 text/Markdown, chunks and locally ranks content, deduplicates by content hash, and preserves source metadata. Retrieval is lexical and user-imported content is unverified. Selected chunks may be sent to Gemini as described in A2/A4. It does not provide authoritative clinical validation.

### RxNorm identity lookup

`MedicationRelatedRepository.lookupIdentity` makes an optional external RxNorm lookup and caches resolved/ambiguous results locally for 12 hours; identity snapshots are then used by the local safety assessment. The medication form explicitly discloses that RxNorm lookup sends entered details to the U.S. National Library of Medicine and is not a safety check. In the actual request path, the medicine name is sent as the RxNorm query; strength/form/route are used locally to filter candidates. The medication detail “Review identity” action should carry the same disclosure consistently. RxNorm is terminology, not an interaction checker.

### Offline and restart behavior

Local CRUD and SQLite history are designed to work offline. Gemini chat/OCR and RxNorm identity resolution require network access and provide error states. Database open configures foreign-key enforcement. Migration and reopen tests cover several historical versions and persistence scenarios, but not every possible real-user upgrade path. The app remains a single-device local-data app; cross-device synchronization is not implemented.

## 7. Data flow and integration problems

| Flow | Current behavior | Functional effect |
|---|---|---|
| Schedule save → dose generation | Schedule form asks reminder controller to refresh; refresh is a no-op when reminders are disabled, and service returns early on denied permission. | Home can have no generated doses despite a saved schedule (R1). |
| Schedule edit/deactivation → reminders | Service filters/cancels notification requests inconsistent with the current schedule. | Notification cancellation works in code, but stale future dose rows remain visible as scheduled (R2). |
| Due time → missed status | No automatic overdue reconciliation exists. | Past doses remain pending until a user changes status (R4). |
| Taken action → stock | Dose status and stock ledger are one transaction. | Unknown/insufficient/mismatched stock blocks the adherence record (R5). |
| Chat → Gemini | Typed message + bounded conversation history + optional local document excerpts. | No local profile/medication/allergy/schedule/dose data reaches the assistant (A1). |
| Medication mutation → safety | Some writes invalidate medication/home state but not the safety provider. | Cached safety findings/counts can be stale (S1). |
| DST gap → dose generation | One nonexistent wall time throws within the generation transaction. | One schedule can roll back all events in that requested window (R3). |

## 8. Security and privacy concerns

1. **Bundled credential — High, confirmed:** A build-time Gemini key is part of the mobile artifact (A3). The key value was not read during this audit.
2. **Medical information leaves the device — confirmed:** Chat text/history and selected knowledge excerpts go to Gemini. A selected prescription image goes to Gemini for OCR. A medicine name is sent to RxNorm for optional identity lookup. No complete local medical database is automatically transmitted.
3. **Consent — Medium, confirmed:** Chat and prescription screens disclose their respective data transfers, but there is no explicit affirmative consent gate before a non-emergency chat request or OCR upload. RxNorm disclosure exists on the medication form; it should also be shown on the detail-screen identity action.
4. **Local data at rest — Medium, suspected exposure depending on device configuration:** SQLite and prescription image bytes are stored in app-private storage without app-level encryption. The main manifest does not declare `allowBackup`, `fullBackupContent`, or `dataExtractionRules`, and no app backup-rule XML was found. Whether actual device/OS backup includes these files depends on target SDK, Android version, and user/device backup settings; it was not verified here. Review backup exclusions and the product’s data-at-rest policy.
5. **No authentication/cloud account:** Records are local to the app installation and rely on Android’s app sandbox/device security. This matches the standalone architecture but does not provide app-level identity, remote recovery, or multi-device protection.
6. **No secret logging observed in the reviewed paths:** Chat/OCR convert provider errors to user-safe errors and no logging interceptor was found in the inspected service configuration. The client-bundled key remains extractable even if logs are clean.

## 9. Test coverage and verification gaps

### Results run for this audit

- **Format:** `dart format --output=none --set-exit-if-changed .` — 96 files formatted, 0 changed.
- **Static analysis:** `flutter analyze` — no issues.
- **Tests:** `flutter test` — all 181 tests passed.
- **Application code changes:** None. No APK rebuild or install was performed for this audit.

### Coverage observed

Tests include SQLite repository persistence, selected database migrations, profile/allergy/condition CRUD, medication/schedule/stock repositories, dose tracking, DST conversions, reminder service/controller behavior with a fake platform, OCR request/parse/retry flows, chat history and retries, Gemini request handling, local knowledge retrieval, safety assessment and dashboard states, and navigation/widget checks.

### Important gaps

- Reminder tests use a fake notification platform; they do not prove Android alarm delivery, OEM battery behavior, permission behavior on-device, reboot restoration, or exact timing.
- The 450-limit test verifies selected/deferred counts, not refill while the app remains closed.
- No test currently verifies that dose rows are generated when notifications are disabled/denied.
- No test verifies future-dose cleanup after schedule edits/deactivation or automatic overdue-dose reconciliation.
- DST tests intentionally confirm that a nonexistent occurrence rolls back the whole range; no test covers isolation of valid schedules from that failure.
- Dose-tracking tests confirm insufficient stock leaves the dose scheduled; no test verifies an adherence-preserving alternative.
- Chat tests explicitly verify the current no-local-context request. There is no context builder, consent gate, or test for personal-record answers.
- Safety tests cover exact identity matches and unavailable interactions, but do not cover provider-cache invalidation after medication mutation or overall status when every check is unavailable.
- Network tests use scripted/mock HTTP adapters; live Gemini/RxNorm behavior and production-key restrictions were not tested.
- The prior APK was installed/launched in an earlier session, but this audit did not test a real reminder delivery or backup/restore behavior on the connected device.

## 10. Prioritized bugs and recommended implementation order

1. **High — Resolve assistant context and consent together (A1, A2).** Build a minimal, question-scoped local context layer; explicitly consent before relevant medical context is sent; test payload minimization and unavailable-vs-empty records.
2. **High — Separate dose-event generation from notifications (R1).** Schedule adherence data must exist independently of notification permission/preferences.
3. **High — Reconcile changed schedules and define missed-dose behavior (R2, R4).** Preserve completed history while preventing obsolete future rows from appearing pending; define a patient-correctable overdue policy.
4. **High — Isolate DST-gap failures (R3).** Decide a safe recurrence policy and ensure one invalid wall time does not roll back unrelated schedules.
5. **High — Protect the Gemini credential and health data (A3, Privacy items 2–4).** Stop treating an APK-bundled API key as secret; document/implement data transfer consent and review local backup/encryption.
6. **High — Refresh safety data on medication mutations (S1).** Invalidate all affected safety providers and test freshness on both home and safety screens.
7. **Medium — Decouple adherence recording from inventory constraints (R5).** Record the user’s stated dose action even when stock is incomplete; represent inventory reconciliation separately.
8. **Medium — Correct safety status semantics and expose identity limitations (S2, S3, S4).** Align summary status with checks performed, retain unresolved allergy warnings, and decide how prescription date bounds define “current.”
9. **High/conditional — Improve reminder coverage or make its limits explicit (R6).** Decide exact versus inexact alarm expectations, provide a refill strategy for the 450 cap/30-day horizon, and execute physical-device tests across reboot, app closure, permissions, and battery restrictions.
10. **Medium — Validate retrieval and external-service behavior at realistic scale (A4).** Test lexical retrieval limits and follow-up queries; profile all-chunk ranking with realistic document volumes and review external data disclosures.

This audit identifies multiple implementation and integration gaps despite the passing local test suite. Those tests establish the covered local behaviors only; they do not establish clinical safety, correct AI personalization, or reliable Android reminder delivery.
