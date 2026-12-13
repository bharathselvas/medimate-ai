# <img src="frontend/assets/branding/logo.svg" alt="" width="40" align="top"> MediMate Mobile

> An offline medicine reminder for Android, designed to be easy for older people.

Everything is stored on the phone. There is no account and no server. An
internet connection is needed only for the optional AI features.

![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-3.14-0175C2?logo=dart&logoColor=white)
![SQLite](https://img.shields.io/badge/SQLite-on%20device-003B57?logo=sqlite&logoColor=white)

<p>
  <img src="docs/screenshots/today.png" alt="Today screen" width="280">
</p>

> [!IMPORTANT]
> MediMate is not a medical device. It does not diagnose, prescribe, or replace
> a doctor or pharmacist. Do not rely on it as your only reminder for critical
> medicines: phone battery savers can delay or block notifications.

## Features

- **Today screen:** doses grouped by time, large text, one "I took them all" button, with Undo.
- **Reminders:** exact-time notifications with the alarm sound, and "I took it" / "Snooze 10 min" buttons.
- **Medicines and schedules:** weekday schedules, time zones and daylight-saving changes, stock tracking with low-stock notices.
- **Prescription scan (optional):** Gemini reads a photo; you check every field before it is saved.
- **Assistant and safety checks (optional):** uses your own records only when you allow it.

## Tech

Flutter, Riverpod, GoRouter, `sqflite`, `flutter_local_notifications`, Google Gemini.

## Install

Download `MediMate-v1.0.0.apk` from the
[latest release](https://github.com/bharathselvas/medimate-ai/releases/latest)
on an Android phone, open it, and allow installing from that source.

## Run it

```bash
cd mobile/frontend
flutter pub get
flutter run
```

To start with sample data: `flutter run --dart-define=MEDIMATE_SEED_DEMO=true`.

## Build the APK

```bash
cd mobile/frontend
flutter build apk --release
# build/app/outputs/flutter-apk/app-release.apk
```

Release signing reads `android/key.properties` (not in git). Without it, the
build falls back to Flutter's debug key.

## Gemini key

The app works without one. To use prescription scan and the assistant, each
user adds their own free key from <https://aistudio.google.com/apikey>:
tap the gear icon, paste the key, and save. The app checks it with Google and
keeps it only on that phone.

Do not build a shared APK with `--dart-define` or `config/secrets.json`
containing a key: anyone can extract it.

## Tests

```bash
cd mobile/frontend
flutter analyze
flutter test   # 205 tests
```

## Limitations

- Android only.
- Reminders have not yet been verified across phone brands.
- The app does not sync with other devices or alert family members.
