# MediMate AI

Flutter medication companion with locally stored medication, prescription,
and AI chat history. Prescription images are copied into app-private storage.
Prescription OCR and non-emergency chat requests go directly from the app to
Gemini; neither workflow uses FastAPI. Emergency chat guidance is generated
locally. An optional local knowledge library indexes imported UTF-8 text and
Markdown documents in SQLite and retrieves excerpts locally before chat.

## Run locally

Install Flutter for your platform, then from `frontend/`:

```bash
flutter pub get
flutter run
```

Without a Gemini key, the app still starts and local features remain available.
To enable the demonstration OCR and chat integrations, supply a Gemini API key
at build/run time:

```bash
flutter run \
  --dart-define=GEMINI_API_KEY=YOUR_GEMINI_API_KEY \
  --dart-define=GEMINI_MODEL=gemini-3.5-flash-lite
```

`GEMINI_API_KEY` and the default model are centralized in
`lib/core/config/gemini_config.dart`. Keep the key out of source control,
logs, screenshots, and shared build commands.
The app sends only chat text and bounded conversation history—not local
medication, profile, or allergy records. When a medical question matches an
imported local document, only a bounded set of relevant excerpts and their
user-provided source metadata is sent to Gemini. Otherwise, no knowledge-base
context is sent. Imported documents and source details are not independently
verified; local retrieval is lexical and limited to the documents added by the
user. The app does not bundle a comprehensive medical reference corpus. PDF
extraction and scanned-document OCR are not supported. Chat does not provide
verified medical advice or interaction checks. Prescription OCR output is
unverified transcription assistance; users
must review and edit its fields before local confirmation. OCR does not infer
a medication schedule. A key embedded in a Flutter application or APK can be
extracted; this client-side configuration is only appropriate for a controlled
demonstration, not production. Use a protected server-side integration for
production deployments.

## Validation

Run the formatter, static analysis, and tests from `frontend/`:

```bash
dart format .
flutter analyze
flutter test
```

Automated OCR and chat tests mock Gemini responses and do not require a key or
consume API quota. A real Gemini request requires network access and a
separately configured key.

## Standalone Android

The Android app does not require the Python backend, a development server, or
a cloud database. Medication records, profile details, schedules, dose history,
stock, prescription archive, conversation history, and imported knowledge
documents are stored locally. Medication reminders use inexact Android
notifications and may be delayed by the operating system.

Online features are limited to Gemini chat/OCR and optional RxNorm terminology
lookup. Local medication management, local document retrieval, and saved chat
history remain available offline. RxNorm lookup is not an interaction check,
and the app has no verified drug-interaction dataset.

The Android build uses a minimum SDK of 24 (Android 7.0) and target SDK 36.
The default Flutter APK includes `armeabi-v7a`, `arm64-v8a`, and `x86_64`.
The configured release build is signed with the local debug key for
demonstration only; configure a private production signing key outside source
control before distribution.

To run on an attached Android device from Fedora Linux, enable USB debugging,
approve the device's debugging prompt, then run:

```bash
cd frontend
flutter pub get
flutter devices
flutter run -d DEVICE_ID
```

Gemini can be enabled for a demonstration by adding the compile-time
`--dart-define=GEMINI_API_KEY=YOUR_GEMINI_API_KEY` and optional
`--dart-define=GEMINI_MODEL=gemini-3.5-flash-lite` flags to `flutter run`.
Do not commit a real key. An APK containing a Gemini key is extractable and
must not be treated as production-secure.
