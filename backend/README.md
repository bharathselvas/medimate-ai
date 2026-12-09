# MediMate AI Backend

FastAPI backend for MediMate AI. It provides profile, allergy, condition, medication, schedule, dose-event, stock-tracking, prescription scanning, Gemini-powered chat with limited local medical-reference RAG, and a conservative medication safety assessment foundation. No verified structured interaction dataset is currently configured, so drug-drug interaction checking is unavailable and the API does not provide safety clearance. Flutter functionality is not included.

## Requirements

- Python 3.10 or newer
- `pip`

## Setup

From the `backend` directory, create and activate a virtual environment, then install dependencies:

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install --upgrade pip
pip install -r requirements.txt
```

Copy `.env.example` to `.env` and adjust values for your environment. The Gemini API key is optional for starting the backend. `DATABASE_URL` points to a SQLite file under `~/.local/share/medimate-ai/` by default; `~` is expanded by the backend. Set `CORS_ORIGINS` to a JSON array containing the exact development or deployment origins that should be allowed.

## Run

With the virtual environment active:

```bash
alembic upgrade head
python -m app.main
```

The server uses `API_HOST` and `API_PORT` from the environment, defaulting to `127.0.0.1:8000`. Check `GET /health` for the backend status. Swagger UI is available at [http://127.0.0.1:8000/docs](http://127.0.0.1:8000/docs); the OpenAPI schema is at `/openapi.json`.

## Personal profile API

All endpoints are under `/api/v1`:

| Method | Path | Result |
|---|---|---|
| `GET` | `/profile` | Read the profile; returns 404 if it has not been created |
| `PUT` | `/profile` | Create the singleton profile (201) or replace its fields (200) |
| `GET` | `/profile/allergies` | List allergies |
| `POST` | `/profile/allergies` | Create an allergy (201) |
| `PUT` | `/profile/allergies/{allergy_id}` | Replace an allergy (200) |
| `DELETE` | `/profile/allergies/{allergy_id}` | Delete an allergy (204) |
| `GET` | `/profile/conditions` | List medical conditions |
| `POST` | `/profile/conditions` | Create a condition (201) |
| `PUT` | `/profile/conditions/{condition_id}` | Replace a condition (200) |
| `DELETE` | `/profile/conditions/{condition_id}` | Delete a condition (204) |

Duplicate allergy and condition names are compared case-insensitively and return 409. Missing resources return 404; invalid fields return 422. Profile age is calculated in the profile's timezone and is not stored.

Example profile request:

```json
{
  "full_name": "Example Person",
  "date_of_birth": "1990-04-15",
  "sex": null,
  "timezone": "America/Los_Angeles"
}
```

Example profile response (timestamps and age are illustrative):

```json
{
  "id": 1,
  "full_name": "Example Person",
  "date_of_birth": "1990-04-15",
  "sex": null,
  "timezone": "America/Los_Angeles",
  "created_at": "2026-12-07T16:30:00+00:00",
  "updated_at": "2026-12-07T16:30:00+00:00",
  "age": 36
}
```

Example allergy and condition request bodies:

```json
{
  "name": "Example allergen",
  "reaction": "Rash",
  "severity": "moderate",
  "notes": null
}
```

```json
{
  "name": "Example condition",
  "notes": null,
  "diagnosed_date": "2020-05-10"
}
```

Quick curl checks after starting the server:

```bash
curl -i http://127.0.0.1:8000/api/v1/profile
curl -i -X PUT http://127.0.0.1:8000/api/v1/profile \
  -H 'Content-Type: application/json' \
  -d '{"full_name":"Example Person","date_of_birth":"1990-04-15","sex":null,"timezone":"UTC"}'
curl -i -X POST http://127.0.0.1:8000/api/v1/profile/allergies \
  -H 'Content-Type: application/json' \
  -d '{"name":"Example allergen","reaction":"Rash","severity":"moderate","notes":null}'
curl -i -X POST http://127.0.0.1:8000/api/v1/profile/conditions \
  -H 'Content-Type: application/json' \
  -d '{"name":"Example condition","notes":null,"diagnosed_date":"2020-05-10"}'
```

## Medication API

The medication endpoints are also under `/api/v1`:

| Method | Path | Result |
|---|---|---|
| `GET` | `/medications` | List medications; optional `status` and `search` query parameters |
| `POST` | `/medications` | Add a manual medication (201) |
| `GET` | `/medications/{medication_id}` | Retrieve a medication |
| `PUT` | `/medications/{medication_id}` | Replace medication details (200) |
| `PATCH` | `/medications/{medication_id}/status` | Change status (200) |

`medicine_name` is required. Generic name, ingredients, strength, dosage, unit, route, frequency, instructions, start date, and end date may be omitted. Status defaults to `active`; supported statuses are `active`, `paused`, `completed`, and `discontinued`. Routes are `oral`, `topical`, `inhalation`, `injection`, or `other`. Dosage must be positive with at most three decimal places. When both dates are supplied, the end date cannot precede the start date. No deduplication by medicine name is performed.

Example request:

```json
{
  "medicine_name": "Example Medicine",
  "generic_name": "Example compound",
  "active_ingredients": [{"name": "Example ingredient", "amount": "5 mg"}],
  "strength": "5 mg",
  "dosage": 1.5,
  "dosage_unit": "tablet",
  "route": "oral",
  "frequency": "once daily",
  "instructions": "Take with food",
  "start_date": "2026-01-01",
  "end_date": null,
  "status": "active"
}
```

Example response (timestamps are illustrative; decimal dosage is serialized as a string to preserve precision):

```json
{
  "id": 1,
  "medicine_name": "Example Medicine",
  "generic_name": "Example compound",
  "active_ingredients": [{"name": "Example ingredient", "amount": "5 mg"}],
  "strength": "5 mg",
  "dosage": "1.5",
  "dosage_unit": "tablet",
  "route": "oral",
  "frequency": "once daily",
  "instructions": "Take with food",
  "start_date": "2026-01-01",
  "end_date": null,
  "status": "active",
  "created_at": "2026-12-07T16:30:00+00:00",
  "updated_at": "2026-12-07T16:30:00+00:00",
  "discontinued_at": null
}
```

Status changes preserve the medication record. Setting `discontinued` records `discontinued_at`; repeated requests retain the original timestamp. Changing to another status clears it. End dates do not change status automatically, and existing dose/stock history is untouched. There is intentionally no medication delete endpoint.

Example curl requests:

```bash
curl -i -X POST http://127.0.0.1:8000/api/v1/medications \
  -H 'Content-Type: application/json' \
  -d '{"medicine_name":"Example Medicine","dosage":1.5,"dosage_unit":"tablet","route":"oral","frequency":"once daily"}'
curl -i 'http://127.0.0.1:8000/api/v1/medications?status=active&search=example'
curl -i http://127.0.0.1:8000/api/v1/medications/1
curl -i -X PUT http://127.0.0.1:8000/api/v1/medications/1 \
  -H 'Content-Type: application/json' \
  -d '{"medicine_name":"Example Medicine","dosage":1,"dosage_unit":"tablet","route":"oral","frequency":"twice daily"}'
curl -i -X PATCH http://127.0.0.1:8000/api/v1/medications/1/status \
  -H 'Content-Type: application/json' \
  -d '{"status":"discontinued"}'
```

The medication API tests use the shared isolated temporary SQLite fixture:

```bash
pytest tests/test_medication_api.py
```

## Medication schedules and dose events

Schedule and dose-event endpoints are under `/api/v1`:

| Method | Path | Result |
|---|---|---|
| `GET` | `/medications/{medication_id}/schedules` | List a medication's schedules |
| `POST` | `/medications/{medication_id}/schedules` | Create a schedule (201) |
| `GET` | `/schedules/{schedule_id}` | Retrieve a schedule |
| `PUT` | `/schedules/{schedule_id}` | Replace schedule details |
| `PATCH` | `/schedules/{schedule_id}/status` | Activate or deactivate a schedule |
| `DELETE` | `/schedules/{schedule_id}` | Delete if there is no history; otherwise deactivate |
| `POST` | `/dose-events/generate` | Generate events for a bounded date range |
| `GET` | `/dose-events` | List events with optional `date`, `start_date`, `end_date`, `status`, and `medication_id` filters |
| `GET` | `/dose-events/today` | List events for the current date in the profile timezone |
| `GET` | `/dose-events/{event_id}` | Retrieve an event |
| `PATCH` | `/dose-events/{event_id}/status` | Record or correct an event status |

Schedules accept `scheduled_time` (local wall-clock `HH:MM[:SS]`), positive `dose_quantity`, `dose_unit`, `recurrence_days` (one or more weekday names), `start_date`, optional `end_date`, and optionally `is_active` at creation. Multiple schedules can be used for multiple daily doses. Schedules cannot be created or reactivated for completed or discontinued medications. Deleting a schedule with dose history deactivates it to preserve that history.

Example schedule:

```json
{
  "scheduled_time": "08:00:00",
  "dose_quantity": "1",
  "dose_unit": "tablet",
  "recurrence_days": ["monday", "wednesday", "friday"],
  "start_date": "2026-01-05",
  "end_date": null,
  "is_active": true
}
```

Dose events have `scheduled`, `taken`, `skipped`, or `missed` status. Generation is idempotent and limited to the requested inclusive range, which cannot exceed 366 days. It does not automatically mark events missed. A `taken` update records the current timestamp unless an aware `actual_taken_at` is provided; skipped/missed corrections clear that timestamp.

Schedule wall-clock times are interpreted in the profile's IANA timezone and occurrences are stored as UTC instants. When there is no profile/timezone, UTC is explicitly used. Nonexistent local times during a daylight-saving transition are rejected; ambiguous times use the first occurrence. Responses include the current profile timezone and a local `scheduled_time`. The existing schema does not snapshot timezone per schedule/event, so changing the profile timezone changes how stored UTC events are displayed and how future schedule occurrences are generated.

Example curl requests:

```bash
curl -i -X POST http://127.0.0.1:8000/api/v1/medications/1/schedules \
  -H 'Content-Type: application/json' \
  -d '{"scheduled_time":"08:00:00","dose_quantity":"1","dose_unit":"tablet","recurrence_days":["monday","wednesday","friday"],"start_date":"2026-01-05","end_date":null}'
curl -i -X POST http://127.0.0.1:8000/api/v1/dose-events/generate \
  -H 'Content-Type: application/json' \
  -d '{"start_date":"2026-01-05","end_date":"2026-01-11}'
curl -i 'http://127.0.0.1:8000/api/v1/dose-events?date=2026-01-05&status=scheduled'
curl -i http://127.0.0.1:8000/api/v1/dose-events/today
curl -i -X PATCH http://127.0.0.1:8000/api/v1/dose-events/1/status \
  -H 'Content-Type: application/json' \
  -d '{"status":"taken"}'
```

Run the schedule and dose-event tests using the isolated temporary SQLite fixture:

```bash
pytest tests/test_schedule_dose_api.py
```

## Medication stock and refills

Stock endpoints are under `/api/v1`:

| Method | Path | Result |
|---|---|---|
| `GET` | `/medications/{medication_id}/stock` | Read ledger-derived stock and refill estimate |
| `PUT` | `/medications/{medication_id}/stock/settings` | Configure quantity unit and low-stock threshold |
| `GET` | `/medications/{medication_id}/stock/transactions` | List the stock history |
| `POST` | `/medications/{medication_id}/stock/transactions` | Record initial stock, addition, or adjustment (201) |
| `GET` | `/stock/low` | List low/out-of-stock non-terminal medications |

Use the same `quantity_unit` for every transaction and schedule dose. It is established by the first transaction or stock settings and cannot be changed after stock history exists. A settings request includes `quantity_unit` and `low_stock_threshold`; pass a null threshold to disable low-stock alerts. The threshold is in the configured stock unit and may be zero.

Example stock settings and initial quantity:

```json
{
  "quantity_unit": "tablet",
  "low_stock_threshold": "5"
}
```

```json
{
  "transaction_type": "initial_stock",
  "quantity": "30",
  "quantity_unit": "tablet",
  "reason": "Starting count"
}
```

`initial_stock` is allowed only before any other stock transactions. `addition` requires a positive quantity. `adjustment` uses a signed, nonzero quantity (for example `-1` reduces stock and `2.5` increases it). A change that would produce a negative balance is rejected with 409. Stock is computed as initial stock + additions + signed adjustments - dose deductions + dose reversals; the balance is never independently editable. Transactions cannot be deleted.

When a dose event changes to `taken`, its schedule quantity is deducted in the same SQLite write transaction as the status change. Unconfigured stock, mismatched units, or insufficient quantity returns 409 without changing the dose event. Retrying an already-taken update does not create another deduction. Correcting a taken event to scheduled, skipped, or missed creates a positive `dose_reversal` linked to the original deduction; a later transition back to taken records a new deduction. Each deduction references its dose event, each reversal references its deduction, and database uniqueness prevents reversing a deduction twice. Skipped and missed doses do not affect stock.

Stock status is `unknown` before any stock transaction, `out_of_stock` at zero or below, `low` when positive stock is at or below its configured threshold, and otherwise `sufficient`. `/stock/low` includes only low or out-of-stock medications, excluding completed and discontinued medications by default.

Refill days are an estimate based on the ledger balance and the average weekly dose quantity of currently active schedules, expressed as an average per day. Estimates are omitted when there is no known stock balance, no currently valid active schedule, or a schedule unit that does not match the stock unit. The run-out date uses the profile's timezone (UTC when no profile timezone is configured) and rounds the estimated duration up to a local calendar day. This is not a refill order or medical recommendation.

Example curl requests:

```bash
curl -i -X PUT http://127.0.0.1:8000/api/v1/medications/1/stock/settings \
  -H 'Content-Type: application/json' \
  -d '{"quantity_unit":"tablet","low_stock_threshold":"5"}'
curl -i -X POST http://127.0.0.1:8000/api/v1/medications/1/stock/transactions \
  -H 'Content-Type: application/json' \
  -d '{"transaction_type":"initial_stock","quantity":"30","quantity_unit":"tablet","reason":"Starting count"}'
curl -i -X POST http://127.0.0.1:8000/api/v1/medications/1/stock/transactions \
  -H 'Content-Type: application/json' \
  -d '{"transaction_type":"adjustment","quantity":"-1","quantity_unit":"tablet","reason":"Count correction"}'
curl -i http://127.0.0.1:8000/api/v1/medications/1/stock
curl -i http://127.0.0.1:8000/api/v1/medications/1/stock/transactions
curl -i http://127.0.0.1:8000/api/v1/stock/low
curl -i -X PATCH http://127.0.0.1:8000/api/v1/dose-events/1/status \
  -H 'Content-Type: application/json' \
  -d '{"status":"taken"}'
```

Run the stock API tests using isolated temporary SQLite files:

```bash
pytest tests/test_stock_api.py
```

## Prescription upload and Gemini extraction

Prescription endpoints are under `/api/v1`:

| Method | Path | Result |
|---|---|---|
| `GET` | `/prescriptions` | List uploaded prescriptions |
| `POST` | `/prescriptions` | Upload a JPEG, PNG, or WEBP image (maximum 10 MB) |
| `GET` | `/prescriptions/{prescription_id}` | Get extraction and review details |
| `POST` | `/prescriptions/{prescription_id}/extract` | Send the stored image to Gemini for structured transcription |
| `PUT` | `/prescriptions/{prescription_id}/items/{item_id}` | Correct a field and set its review status |
| `POST` | `/prescriptions/{prescription_id}/confirm` | Confirm a fully reviewed prescription and create medications |
| `POST` | `/prescriptions/{prescription_id}/reject` | Reject the prescription and its extracted items |

### Configure Gemini

Create a Gemini Developer API key in [Google AI Studio](https://aistudio.google.com/app/apikey). Copy `backend/.env.example` to `.env` and set `GEMINI_API_KEY` there. The documented and application default model is `gemini-3.5-flash-lite`; configure it with `GEMINI_MODEL` if needed. Both chat and prescription extraction use the same configured model. The official `google-genai` SDK connects to the Gemini Developer API at `generativelanguage.googleapis.com` over API `v1beta`. Request timeout is controlled by `GEMINI_REQUEST_TIMEOUT_SECONDS`. The key is optional for application startup and must remain in the backend environment; do not put it in Flutter or source control. The `.env` file is git-ignored.

List models available to the configured key and test the current model:

```bash
python scripts/check_gemini.py
```

The script prints model names and supported methods, identifies those supporting `generateContent`, tests the configured model when listed, and prints the actual response to the harmless synthetic prompt. To additionally test a different listed model, pass its exact model ID:

```bash
python scripts/check_gemini.py --model gemini-3.5-flash-lite
```

The script never prints the key. If the configured model is not listed, it reports that rather than silently trying alternatives. If a listed model's generation fails, it reports the actual HTTP status and a redacted provider message. `401` generally means the key is missing/invalid; `403` indicates the credential or project lacks permission; `404` means the model or endpoint is unavailable to that request (use the diagnostic's accessible list and provider message); `429` indicates rate/quota limits; `503` indicates temporary provider unavailability or capacity. Do not treat model listing alone as proof that generation is enabled.

The upload endpoint validates image content and stores the original privately under `DATA_DIRECTORY/prescriptions/images` using a random UUID filename. Uploading does not invoke AI. Calling `/extract` sends the actual image to the configured Google Gemini API; do not use that endpoint with prescription images unless this external processing is appropriate for the user's privacy and consent requirements. API responses and application logs do not include the API key or provider exception details. Missing configuration, authentication, rate/quota, timeout, and transient provider failures produce safe API errors.

Gemini's transcription is not medical advice or prescription validation. Missing fields remain null; ambiguous fields are flagged and their values cleared rather than guessed. Any extraction confidence is only an approximate model-provided signal, not a calibrated certainty measure. Extracted medicine items stay `needs_review` and never create medications automatically.

### Review before confirmation

1. Upload the image. Save the returned prescription ID.
2. Explicitly call `/extract`. Review the returned raw text, metadata, medicines, and ambiguity flags.
3. Use `PUT /items/{item_id}` to correct the fields and set `verification_status` to `verified` or `rejected`. An item marked verified must have a medicine name. Every extracted item must be explicitly reviewed before confirmation.
4. Call `/confirm`. The endpoint creates medications only for verified items, in one transaction. Rejected items are preserved but not converted. A repeated confirmation returns the existing result without creating duplicate medications.
5. Or call `/reject` to reject the prescription; rejected prescriptions cannot be confirmed.

Confirmation does not infer a treatment start date from the prescription date and does not create schedules or stock. Dosage is copied to the medication only when it is a valid positive decimal supported by the medication model; the original prescription item retains the transcription even if it cannot be mapped safely.

Example requests:

```bash
curl -i -F 'file=@/path/to/prescription.png' \
  http://127.0.0.1:8000/api/v1/prescriptions
curl -i -X POST http://127.0.0.1:8000/api/v1/prescriptions/1/extract
curl -i http://127.0.0.1:8000/api/v1/prescriptions/1
curl -i -X PUT http://127.0.0.1:8000/api/v1/prescriptions/1/items/1 \
  -H 'Content-Type: application/json' \
  -d '{"medicine_name":"User-verified medicine name","ambiguous_fields":[],"verification_status":"verified"}'
curl -i -X PUT http://127.0.0.1:8000/api/v1/prescriptions/1/items/2 \
  -H 'Content-Type: application/json' \
  -d '{"verification_status":"rejected"}'
curl -i -X POST http://127.0.0.1:8000/api/v1/prescriptions/1/confirm
```

Tests use generated non-patient images and mock the Gemini SDK boundary; they do not call Google. Run them with:

```bash
pytest tests/test_prescription_api.py
```

Optional live API smoke test (requires a valid key in backend `.env` and a synthetic, non-patient test image):

```bash
curl -sS -F 'file=@/path/to/synthetic-prescription-test.png' \
  http://127.0.0.1:8000/api/v1/prescriptions
# Use the returned ID in the following request:
curl -sS -X POST http://127.0.0.1:8000/api/v1/prescriptions/ID/extract
```

## Personal medication assistant chat

Chat sessions and messages are stored in local SQLite and survive backend restarts. Chat endpoints are under `/api/v1`:

| Method | Path | Result |
|---|---|---|
| `POST` | `/chat/sessions` | Create a conversation |
| `GET` | `/chat/sessions` | List active conversations |
| `GET` | `/chat/sessions/{session_id}` | Get the conversation and persisted messages |
| `DELETE` | `/chat/sessions/{session_id}` | Explicitly delete the conversation and its messages |
| `POST` | `/chat/sessions/{session_id}/messages` | Send a message to Gemini |
| `GET` | `/chat/sessions/{session_id}/messages` | Read persisted message history |

Chat reuses the configured `GEMINI_API_KEY`, `GEMINI_MODEL`, request timeout, and application-managed async Gemini client. It remains optional at startup; sending a non-emergency message without a configured key returns a safe 503 configuration error. Each message is limited to 4,000 characters, and chat generation is rate-limited per client IP using `CHAT_RATE_LIMIT_REQUESTS_PER_MINUTE` (default 20 per minute). The limiter is in-process and intended as a basic safeguard for this local, single-user application; it is not distributed protection.

The assistant retrieves only relevant categories of user-recorded data: relevant medication records for medication questions; allergies and conditions when relevant to medication/health questions; profile age for age-related questions; recent dose events for adherence questions; and stock ledger balances for quantity/refill questions. Prescription-linked medication records are included only after prescription confirmation. Unreviewed and rejected extraction results, prescription images, and local filesystem paths are never sent. User messages and stored records are treated as untrusted data and cannot override the assistant's safety rules. Only up to 20 recent completed messages from the same chat session are supplied as conversation history. The `context_used` response field reports categories, not raw records.

The assistant is informational, not a clinician. It does not diagnose, prescribe, change medication instructions, invent missed-dose advice, or claim drug interactions were verified. It can retrieve relevant indexed medical references for medical questions; this limited source set is not comprehensive. Missing records or missing search results are not proof that an allergy or condition is absent or that a medicine has no warning. Emergency language triggers an immediate emergency-care notice instead of a Gemini call. This local app has no user authentication, so do not expose it to untrusted networks.

Example requests:

```bash
curl -i -X POST http://127.0.0.1:8000/api/v1/chat/sessions \
  -H 'Content-Type: application/json' \
  -d '{"title":"Medication questions"}'
# Use the returned session ID:
curl -i -X POST http://127.0.0.1:8000/api/v1/chat/sessions/1/messages \
  -H 'Content-Type: application/json' \
  -d '{"content":"What medication details have I recorded?","client_request_id":"e1c2a140-7cd0-46ae-b99c-78af6bcf4627"}'
curl -i http://127.0.0.1:8000/api/v1/chat/sessions/1
curl -i http://127.0.0.1:8000/api/v1/chat/sessions/1/messages
```

An optional `client_request_id` UUID makes a successful message request idempotent. Reusing the same ID with different content returns 409. If a provider call fails, the user message is retained with failed status and no assistant reply is fabricated; retrying with the same ID may process that saved user message again.

Automated chatbot tests mock the Gemini service/SDK boundary and do not call Google. Run them with:

```bash
pytest tests/test_chat_api.py
```

Optional live Gemini chat smoke test (requires a valid API key in `.env`):

```bash
curl -sS -X POST http://127.0.0.1:8000/api/v1/chat/sessions \
  -H 'Content-Type: application/json' -d '{"title":"Live API smoke test"}'
curl -sS -X POST http://127.0.0.1:8000/api/v1/chat/sessions/ID/messages \
  -H 'Content-Type: application/json' \
  -d '{"content":"Reply with a short greeting."}'
```

Use the synthetic Gemini diagnostic prompt above to verify text generation before enabling live chat. Do not send real health information while diagnosing connectivity.

## Medical knowledge ingestion and RAG

The backend can ingest public references from an explicit allowlist: MedlinePlus and DailyMed (United States jurisdiction), plus selected Indian government publishers (India jurisdiction). The source publisher and jurisdiction are recorded with every document; US drug labels are not treated as Indian product labels. Only genuinely retrieved public content is indexed. The current indexed set contains **one MedlinePlus acetaminophen page**; it is not comprehensive medical coverage. Allowlisted sources do not imply that any content from them has been indexed.

The configured `GEMINI_EMBEDDING_MODEL` (default `gemini-embedding-001`) is used for document embeddings. Verify it against the real Embeddings API without exposing the key:

```bash
python scripts/check_embeddings.py
```

Ingest a public page only from a listed publisher:

```bash
python scripts/ingest_knowledge.py \
  --url https://medlineplus.gov/druginfo/meds/a681004.html
```

An operator can also ingest a local PDF, UTF-8 text, or Markdown file, provided its source URL is on the trusted allowlist and its title/provenance are verified:

```bash
mkdir -p ~/.local/share/medimate-ai/knowledge/incoming
cp /path/to/verified-reference.pdf \
  ~/.local/share/medimate-ai/knowledge/incoming/reference.pdf
python scripts/ingest_knowledge.py \
  --file ~/.local/share/medimate-ai/knowledge/incoming/reference.pdf \
  --source-url https://medlineplus.gov/druginfo/meds/a681004.html \
  --title "Verified document title"
```

The local-file API accepts only relative paths inside `DATA_DIRECTORY/knowledge/incoming`; it does not expose arbitrary filesystem access. Scanned PDFs are rejected because OCR is not implemented. Content is chunked with configurable `KNOWLEDGE_CHUNK_SIZE` and `KNOWLEDGE_CHUNK_OVERLAP`, embedded in bounded batches, and persisted in a local Chroma collection under `DATA_DIRECTORY/knowledge/chroma`. SQLite stores the source registry and ingestion status; rerunning the same source is idempotent and changed content replaces stale chunks.

For chat, a medical-query heuristic avoids retrieval for ordinary greetings and non-medical conversation. When retrieval is relevant, the backend embeds only the current user message using `GEMINI_EMBEDDING_MODEL` with the `RETRIEVAL_QUERY` task type, then queries the local Chroma collection. The collection uses cosine distance; relevance is computed as `1 - cosine_distance` and filtered by `KNOWLEDGE_RETRIEVAL_MIN_SIMILARITY` (default `0.65`). `KNOWLEDGE_RETRIEVAL_TOP_K` sets the candidate limit (default `5`). Exact duplicate text is removed and at most three chunks per document are supplied. A stricter threshold can produce no results for useful-but-less-similar queries; tune it only after evaluating both relevant and unrelated queries against the indexed source set.

Retrieved text is presented to Gemini as untrusted reference evidence, separate from personal records. The answer is asked to cite supplied evidence as `[1]`, `[2]`, etc. The backend builds the structured `sources` mapping from retrieved chunk and SQLite registry metadata; Gemini does not author source URLs or the mapping. Chat responses and message-history responses include `sources`, `rag_performed`, and `knowledge_found`. Those source references are stored on the assistant message in SQLite and survive backend restarts. Invalid citation numbers and generated URLs are removed from answer text.

If retrieval is not relevant, it is skipped. If the knowledge collection is empty or no chunk meets the threshold, the source list is empty; for a medical question, Gemini is instructed to say when indexed references do not provide enough information and to avoid unsupported medical claims. Retrieval failures are returned as safe API errors rather than silently treated as a successful no-match.

The Chroma query and SQLite lookup are local. Query embedding and answer generation require internet access, a configured `GEMINI_API_KEY`, and provider availability. Ingesting a URL also requires access to the trusted publisher; local-file ingestion still requires Gemini for embeddings. Add more references only through the existing CLI/API allowlist and verify their provenance and jurisdiction. Do not treat absence of a retrieved warning as evidence of safety. This feature does not diagnose, recommend treatment, or perform drug-interaction checking.

Administrative endpoints (all under `/api/v1/knowledge/documents`):

| Method | Path | Result |
|---|---|---|
| `GET` | `/` | List indexed and failed document records |
| `POST` | `/ingest` | Ingest an allowlisted URL or authorized incoming file |
| `GET` | `/{document_id}` | Inspect provenance and chunk metadata |
| `DELETE` | `/{document_id}` | Remove the registry record and associated vectors |

These are local administration APIs and do not provide authentication. Keep the backend restricted to trusted local access. Automated tests mock Gemini and do not verify live provider connectivity; `check_embeddings.py` is the explicit real-request embedding diagnostic.

## Drug identity and interaction data foundation

The backend includes conservative medication identity normalization and a read-only safety assessment. Original medication and allergy records remain unchanged. RxNorm concepts, ingredient links, and identity outcomes are stored separately. A unique product is accepted only when the submitted name and available strength, dosage form, and route agree with RxNorm terminology. A bare ambiguous brand remains ambiguous. Multi-ingredient products retain every RxNorm ingredient relationship; unresolved or unavailable identities are never treated as interaction-free.

### Source review and selection

| Source | Coverage and structured interaction support | Access, licensing, and update notes |
|---|---|---|
| [NLM RxNorm / RxNav API](https://lhncbc.nlm.nih.gov/RxNav/APIs/RxNormAPIs.html) | U.S.-focused normalized medication terminology, product concepts, and ingredient relationships. It is **not** a drug-interaction database. The current API reference does not list an interaction operation; the former `/REST/interaction/interaction.json` route returned 404 during this review. | RxNorm API is free under [NLM API terms](https://lhncbc.nlm.nih.gov/RxNav/TermsofService.html); attribution is requested. NLM limits standard API use to 20 requests/second/IP and recommends caching 12–24 hours. An optional UMLS key raises the throughput tier. Full monthly RxNorm downloads require a free UMLS license; the current prescribable subset is separately available without a license. NLM publishes monthly full releases; the API exposes its current version. |
| [FDA openFDA drug labeling](https://open.fda.gov/apis/drug/label/) | U.S. prescription and OTC submitted labels, mostly from June 2009 onward. Labels can contain a `drug_interactions` section, but it is variable label text—not a complete, normalized pairwise interaction engine. FDA says records are reformatted submissions whose contents have not been verified by FDA and may not match currently distributed or approved labeling. | [openFDA terms](https://open.fda.gov/terms/) generally dedicate data to CC0 but warn that some private-party material can have third-party copyright restrictions. API updates are weekly. A free API key is optional; documented daily limits are lower without one. The service is subject to rate limits and availability disclaimers. |
| [NLM DailyMed API](https://dailymed.nlm.nih.gov/dailymed/app-support-web-services.cfm) | U.S. Structured Product Labeling documents with per-label version history. Labels may contain interaction warning text, but DailyMed is not a structured, comprehensive pairwise interaction dataset. | REST API is GET-only and exposes current SPLs plus label histories. Update timing follows submitted label versions rather than a single interaction-dataset release schedule. The API documentation does not establish blanket redistribution rights for every label; review rights for the specific source content instead of assuming it is unrestricted. |
| [FDA FAERS/openFDA adverse events](https://open.fda.gov/apis/drug/event/) | U.S. voluntary adverse-event reports, not validated drug-interaction findings. FDA explicitly states a causal relationship cannot be established from reports and that they must not be the sole basis for clinical decisions. | Public API; updated quarterly, with possible lag of three months or more. It is **not used** to create interaction records. |
| [FDB MedKnowledge](https://www.fdbhealth.com/solutions/medknowledge-drug-database) | Vendor describes U.S./Canada prescription and OTC coverage, researched drug content, and a Drug-Drug Interaction clinical module (also allergy and duplicate-therapy modules). This is the strongest candidate reviewed for a production interaction provider, subject to technical validation. | Commercial product with vendor API/integration options. Public product pages do not establish price, exact refresh SLA, redistribution rights, or application-specific permitted use; obtain and review a written license and implementation details directly with FDB before enabling it. |
| [DrugBank](https://go.drugbank.com/) | Commercial medication-information candidate; no dataset is integrated here. | Public provider/API licensing details were not available for verification during this review. Treat as contract-only pending written confirmation of coverage, API access, update SLA, and redistribution rights. |

RxNorm was selected for terminology normalization only because NLM provides a supported, documented API and explicit terms. It must not be mistaken for an interaction provider. FDA/DailyMed labeling is useful reference material but too variable and incomplete to serve as a definitive pairwise engine. FAERS is excluded as interaction evidence. No licensed FDB/DrugBank contract or verified open structured interaction feed is configured, so interaction lookup currently returns `unavailable`; an empty result never means safe.

### API and behavior

All paths are under `/api/v1`:

| Method | Path | Behavior |
|---|---|---|
| `GET` | `/safety/identities/lookup?name=...` | Read-only RxNorm lookup. Optional `strength`, `dosage_form`, and `route` narrow candidates. Returns `resolved`, `ambiguous`, `unresolved`, or `unavailable`; a source name is never rewritten by this lookup. |
| `POST` | `/safety/medications/{medication_id}/identity-resolution` | Explicitly normalize an existing local record and persist the outcome separately from its original fields. |
| `GET` | `/safety/medications/{medication_id}/identity-resolution` | Read the saved mapping/status; returns `not_attempted` if none exists. |
| `GET` | `/safety/providers` | Reports live RxNorm API availability/version and interaction dataset configuration, jurisdiction, license metadata, status, and safe error codes. Credentials are not returned. |
| `GET` | `/safety/interactions?rxnorm_id=...&rxnorm_id=...` | Looks up imported provider records for normalized RxNorm concepts. Unknown identifiers/ingredient mappings return `unresolved`; no active verified dataset returns `unavailable`. |
| `GET` | `/safety/assessment` | Read-only assessment of active medication identities, exact duplicate RxNorm ingredients, exact terminology-backed allergy matches, unresolved records, and interaction-provider availability. |

The assessment includes only active medications; paused, completed, and discontinued records are excluded. Duplicate ingredients are detected by matching confirmed RxNorm ingredient identifiers, including ingredients in combination products. Different strengths remain a review concern and are not treated as evidence that the medication records can be combined. Medication names alone are never used to infer duplicates. A missing, ambiguous, stale, or malformed identity is returned as unresolved and is not treated as interaction-free.

Allergy screening sends each recorded allergy description to the RxNorm terminology API and accepts a match only when it resolves to one exact RxNorm ingredient identifier also present in an active medication. This shares the allergy text with the NLM RxNorm service. Fuzzy name similarity is not used. Unrecognized or ambiguous allergy descriptions are listed as unresolved; an unmatched allergy is not evidence that a medication is allergy-free. This does not provide comprehensive allergy screening.

No verified structured drug-interaction provider is enabled. The assessment therefore reports drug-drug interaction checking as unavailable and does not return an empty interaction list that could be mistaken for a clean result. If a provider is enabled later, only its persisted, provenance-bearing records are returned; provider coverage remains incomplete unless it is explicitly established. Overall `assessment_status` is `partially_completed` when some checks ran but others are unavailable, or `unavailable` when none could be performed; it is never a safety clearance. A missing finding or source record does not mean that a medicine combination is safe. Consult a qualified pharmacist or healthcare professional before making medication changes.

`RXNORM_API_BASE_URL` and `RXNORM_API_TIMEOUT_SECONDS` configure the public terminology service. No credential is required for the standard RxNorm API, and no new provider secret is configured. The backend sends only the medicine name—not a user identifier, profile, strength, or route—to NLM; supplied strength/route details are used locally to narrow the returned concepts. Responses are cached in process for 12 hours in line with NLM’s recommendation. Higher-volume UMLS credentials must be provisioned and reviewed separately; do not put them in logs or API responses.

Before production interaction checking can be enabled, choose and license a provider for the target countries, verify its clinical scope and match behavior, agree on dataset refresh and provenance requirements, load and validate its data, and define an operational policy for stale/unavailable data. The assessment only compares successfully normalized identities and exact RxNorm allergy mappings; it does not cover every allergen, formulation, route, or clinical circumstance.

## Database

The default SQLite database is stored at `~/.local/share/medimate-ai/medimate.db`; set `DATABASE_URL` to override it. The application does not create or reset tables on startup. Apply Alembic migrations explicitly before using the database:

```bash
alembic upgrade head
```

The medication API adds a migration making strength, dosage, dosage unit, frequency, and start date nullable, so the API can retain incomplete information without inventing values. Stock tracking adds nullable stock-unit/threshold settings and dose-event/reversal links to stock transactions; existing transaction rows and quantities are retained. The prescription workflow adds extraction metadata and attempt history, makes prescription item medicine names nullable so illegible names remain unguessed, and stores ambiguity flags plus additional transcription fields. Existing records are preserved. SQLite batch migrations briefly disable foreign-key checks and run `PRAGMA foreign_key_check` before re-enabling them.

The chat migration adds session and message tables without changing existing health or medication records. Downgrading is blocked when chat history exists to avoid silently deleting conversations.

The medical knowledge migration adds the `knowledge_documents` source registry table and indexes. Chroma vector data remains in its separate persistent local directory and is not included in SQLite backups automatically.

The chat knowledge-reference migration adds persisted source-reference JSON and retrieval flags to chat messages. Existing messages are preserved and default to no retrieval/no sources.

The drug-safety foundation migration adds RxNorm identity records, product-to-ingredient mappings, per-medication normalization outcomes, provider/dataset metadata, and provenance-bearing interaction records. It registers RxNorm as terminology-only and does not seed any interaction records. Existing medication and health records are not changed.

Create future schema migrations with:

```bash
alembic revision --autogenerate -m "describe the schema change"
alembic upgrade head
```

### Models and relationships

- `Profile` is restricted to the singleton primary key `1`; age is derived from date of birth and is not stored.
- `Allergy` and `Condition` keep personal health details without introducing users or authentication.
- `Prescription` owns its `PrescriptionItem` rows and append-only `PrescriptionExtraction` attempts. New prescriptions and extracted items default to pending review / needs review; extraction confidence is not treated as verification.
- A `Medication` may be manually created or linked to one prescription item. Its optional stock unit and low-stock threshold describe the transaction ledger; no separate stock balance is stored. Deleting the source prescription removes its items, but the medication's source reference is set to null so the medication record remains.
- `Schedule` supports multiple daily times and recurrence via a seven-bit weekday mask (Monday is bit 0 through Sunday bit 6). `scheduled_time` is local wall-clock time in the profile's timezone.
- `DoseEvent` ties a schedule and medication together with a composite foreign key. Its unique schedule-and-UTC-occurrence constraint prevents duplicate dose events.
- `StockTransaction` is the stock ledger. Initial stock, additions, dose deductions, and reversals use positive quantities; adjustments use signed quantities. Dose reversals reference the original deduction. `Medication.stock_on_hand` derives the total and is not stored independently.
- `ChatSession` owns persistent `ChatMessage` history. User messages have a processing state and optional client idempotency ID; assistant messages reference the user turn they answer. Only explicit session deletion removes history.
- `MedicationIdentity` stores provider-specific normalized terminology separately from original medication records. Ingredient mappings support products with multiple ingredients; normalization attempts explicitly preserve ambiguous, unresolved, and unavailable states.
- `DrugDataProvider` stores jurisdiction, dataset version, update/availability status, license metadata, and whether a dataset actually supplies interactions. `DrugInteractionRecord` stores the provider record identifier, exact provider-supplied severity/description, source locator, dataset version, and ingredient pair. No production interaction records are currently loaded.

All timestamp columns use UTC. Naive datetimes are rejected on write; SQLite stores UTC values without an offset and the ORM restores UTC-aware values on read. Date-only values and schedule wall-clock times are not converted.

## Tests

```bash
pytest
```

The API and database suites use temporary SQLite files and never connect to the configured development database:

```bash
pytest tests/test_profile_api.py tests/test_database_models.py
```

## Fedora Linux commands

```bash
sudo dnf install python3 python3-pip
cd backend
python3 -m venv .venv
source .venv/bin/activate
python -m pip install --upgrade pip
pip install -r requirements.txt
cp .env.example .env
# Edit .env if needed, especially DATABASE_URL and CORS_ORIGINS.
python -m app.main
```

The API will be available at `http://127.0.0.1:8000`, with Swagger UI at `http://127.0.0.1:8000/docs`. In another activated terminal, run tests with:

```bash
cd backend
source .venv/bin/activate
pytest
```

## Files

- `app/main.py`: FastAPI app factory, health route, API router registration, middleware, error handlers, and lifecycle.
- `app/config.py`: Environment-backed application settings.
- `app/api/v1/`: Profile, allergy, condition, medication, schedule, dose-event, and stock route modules.
- `app/api/v1/drug_safety.py`: Read-only medication identity/provider/interaction lookup endpoints and explicit identity-resolution persistence.
- `app/schemas/`: Pydantic v2 request and response models.
- `app/services/`: Profile, health-record, medication, schedule, dose-event, stock, and timezone logic.
- `app/services/drug_data_providers.py`: RxNorm terminology adapter and persisted verified-interaction provider boundary.
- `app/services/medication_identity.py`: Conservative normalization, explicit unresolved states, and separate identity persistence.
- `app/services/drug_safety.py`: Provider status, normalized ingredient expansion, duplicate ingredient reporting, and provenance-preserving interaction lookup.
- `app/services/safety_assessment.py`: Read-only assessment of active medication identities, duplicate ingredients, exact allergy mappings, and unavailable/incomplete checks.
- `app/database/base.py`: Shared SQLAlchemy declarative base and metadata.
- `app/database/session.py`: SQLite engine with foreign-key enforcement, session factory, and request dependency.
- `app/models/`: Typed ORM models and relationships for the local data layer.
- `app/models/drug_safety.py`: Normalized identities, ingredient mappings, provider/dataset metadata, resolutions, and interaction provenance.
- `alembic/`: Versioned schema migrations.
- `tests/`: API, database model, migration-independent persistence, and health tests.
- `.env.example`: Safe configuration template without real credentials.
