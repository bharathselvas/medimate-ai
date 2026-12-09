# MediMate AI Web — Phase 2 Personalized Assistant Repair Report

**Date:** 2026-12-09. **Scope:** Web assistant and consented knowledge retrieval. Tests used synthetic records and isolated SQLite databases. Existing accounts and chat rows were not changed or migrated.

## Previous behavior

`POST /api/chat` called Gemini for every question. With consent, it serialized up to 80 recent rows from each selected category, including unrelated records. It omitted assistant replies from prompt history, had no stock facts, capped dose rows by insertion order, and placed user document prefixes into the prompt without traceable references. Gemini was asked to infer totals and next doses. A missing key made even database fact questions unavailable.

## Changes and architecture

`backend/app/assistant_retrieval.py` now recognizes supported record questions and answers them from owner-scoped SQLAlchemy queries and Python calculations. The `chat` endpoint still owns consent, conversation persistence, and Gemini calls. Recognized fact questions use the database and do not call Gemini. General explanatory questions call Gemini with a bounded prompt containing only permitted, question-relevant context. The API key remains server-side.

```mermaid
flowchart LR
  Q[Chat question] --> C[Authenticated user and consent]
  C --> I[Question intent]
  I -->|record question| R[Scoped SQLAlchemy retrieval]
  R --> P[Python facts and timezone formatting]
  P --> H[(Conversation history)]
  I -->|general explanation| K[Relevant user document excerpts]
  K --> G[Gemini with untrusted context JSON]
  G --> H
```

All record queries include the authenticated `user_id`. Time calculations use the profile timezone. The next-dose answer stores its dose event ID in the assistant message's existing `sources` field; “Have I already taken it?” re-reads that live event, verifies ownership, and reports its current status. Ambiguous follow-ups request clarification. No database schema change was needed.

## Supported personalized questions

| Question type | Source and calculation |
|---|---|
| Current medications | Active medication rows, filtered by start/end dates |
| Today's medications/schedule | Today's generated dose events in profile timezone |
| Next scheduled dose | Earliest future `upcoming` event in the generated window |
| Missed/overdue doses | Latest 10 recorded missed-window or overdue events, explicitly labelled unconfirmed when automatic |
| Taken today | Today's events marked Taken |
| Low stock | Ledger balance and each active medicine's configured threshold; unknown or inconsistent units are reported as unassessable |
| Allergies and conditions | Only corresponding owner-scoped rows |
| Recent medication history | Latest 10 dose events with recorded status and local date/time |
| Taken this week | Python/SQL count of Taken events from local Monday through today |
| Tomorrow's schedule | Tomorrow's dose events in profile timezone |
| Discontinued medications | Medication rows with discontinued status |
| “Have I already taken it?” | Live lookup of the last referenced dose event in the same conversation |

These answers describe **app records**, not independently verified intake or medical advice. No records yields an explicit empty answer. A safety question receives a fixed limitation statement: available records and name checks cannot establish whether a medicine or combination is safe.

## Consent and privacy

Existing persistent consent preferences and Settings controls remain. `stock` is a new optional consent category; existing accounts must select it before stock answers are available. Fact retrieval checks required categories **before** querying records and states which permission is missing. Consent disabled leaves general Gemini questions available without database context. Revoking consent excludes previously stored personalized turns from later Gemini prompts, including legacy turns whose data provenance cannot be established.

For general explanation questions, the server includes only relevant permitted categories: age if useful, up to 10 allergy/condition rows when relevant, named medications found in the question, and up to three relevant user document excerpts. Schedule/dose/stock tables are not serialized into generic prompts. No personal record values are logged by the new code. Both user and assistant turns are included chronologically for eligible conversation history, capped at 12 recent messages and 1,500 characters per turn. Turns from another conversation or account are never selected.

## Knowledge retrieval

Knowledge remains a local lexical search; no vector service was added. It scores matching words in title/content, ignores documents with zero matches, selects a bounded excerpt around the first match, and limits the result to three documents of 700 characters each. Excerpts carry the actual document ID and title and are labelled unverified. They are serialized in a separate untrusted-data section of the Gemini prompt. If excerpts were supplied, the answer appends their real IDs/titles as **documents supplied as context**, avoiding an unsupported claim that the model cited a specific passage. Prompt injection in an uploaded document is treated as data; prompt instructions explicitly prohibit following it. This prompt boundary reduces risk but cannot guarantee a model will ignore every malicious passage.

Semantic retrieval could improve matches involving synonyms but would require an embedding/index lifecycle, privacy review, and retrieval evaluation. It was not added.

## Medical safety and errors

The prompt forbids diagnosis, prescribing, dose changes, unsupported interaction claims and clearance. It directs urgent symptoms to urgent local care and asks for clarification when important details are missing. Safety questions use a deterministic limitation answer. Provider outputs remain generative and are **not clinically validated**.

Missing key returns a clear 503 for general Gemini requests; database fact answers still work. Credentials/access rejection, unavailable model and quota/rate limits receive distinct non-secret 503 messages. Timeout and other provider failures receive generic retry guidance; an empty provider response returns 502. No chat turn is committed on provider failure. Existing chat history remains stored.

## Files modified

- `backend/app/assistant_retrieval.py` — new scoped intent, fact and document retrieval layer.
- `backend/app/main.py` — consented chat routing, bounded conversation memory, provider prompt/error boundary, stock consent category.
- `backend/tests/test_ai_and_review.py` — revocation assertion now verifies personalized prior context is excluded.
- `backend/tests/test_phase2_assistant.py` — synthetic fact, privacy, memory, document and provider regressions.
- `frontend/src/main.tsx` — adds `stock` to the existing consent choices; no visual redesign.
- `MEDIMATE_PHASE2_AI_REPAIR_REPORT.md` — this report.

**Database changes:** none. The existing `chat_messages.sources` text column stores source metadata for new turns. Existing conversations and messages remain readable.

## Verification results

| Command | Actual result |
|---|---|
| `DATABASE_URL=sqlite:////tmp/medimate-phase2-final.db DEMO_MODE=false PYTHONPATH=backend .venv/bin/pytest -q backend/tests` | **36 passed**; Phase 1 tests included. Three existing deprecation warnings. |
| `cd frontend && npm test` | **3 passed** browser workflows. |
| `cd frontend && npm run build` | **Passed** TypeScript compilation and production build. Existing bundle size warning remains. |
| Limited live Gemini call with synthetic general question and no personal context | **HTTP 503** from the provider path; no live answer verified. No key or patient record was printed or transmitted. Mocked provider tests passed. |

Tests cover all 12 requested fact intents, empty cross-account results, consent disabled/category restrictions, follow-up event lookup, both historical roles, bounded history, document prompt injection as data, missing key, empty response and credential/model/quota failures. The live provider test did not establish current external Gemini availability.

## Remaining limitations

- Intent matching is explicit phrase recognition. Unrecognized wording goes to Gemini as a general question, which may not answer personal-record questions. Users should ask a supported phrasing; broader natural-language parsing would need measured evaluation.
- The assistant's factual answers are based on recorded data; records can be incomplete, stale, or wrong. Auto missed status means an unconfirmed window, not proven non-intake.
- Gemini general explanations can still be inaccurate or ignore prompt instructions. No clinical fact-checking or verified medical corpus exists.
- Existing legacy conversation turns lack source metadata and are withheld from future provider prompts when their privacy provenance is uncertain; they remain visible in the chat history UI.
- Knowledge search is lexical and may miss synonyms or relevant passages. Document labels identify supplied excerpts, not independently verified citations.
- The live Gemini integration returned 503 during this run. Provider availability should be rechecked before a live demonstration.

## Exact run commands

From repository root, install the project's declared dependencies if needed:

```bash
python -m venv .venv
. .venv/bin/activate
pip install -r backend/requirements.txt
cd frontend && npm ci && cd ..
```

Run development servers in separate terminals:

```bash
cd backend
uvicorn app.main:app --reload
```

```bash
cd frontend
npm run dev
```

Open `http://localhost:5174`. `GEMINI_API_KEY` and optional `GEMINI_MODEL` belong in the backend environment. Database fact questions work without a provider key; general explanations require it. Alternatively, run `./run-local.sh` from the repository root and open `http://localhost:8000`.

Phase 2 is complete within scope. Phase 3 has not begun.
