# <img src="web/frontend/public/logo.svg" alt="" width="40" align="top"> MediMate AI

A medication reminder and tracker that comes as a web app and an offline
Android app. Track medicines and daily doses, get reminders, keep a running
stock count, and optionally use Google Gemini to read a prescription photo or
answer questions.

**[Download the Android app (APK)](https://github.com/bharathselvas/medimate-ai/releases/latest)**

<p>
  <img src="web/docs/screenshots/dashboard.png" alt="Web dashboard" width="640">
  <img src="mobile/docs/screenshots/today.png" alt="Android Today screen" width="220">
</p>

> [!IMPORTANT]
> MediMate is not a medical device. It does not diagnose, prescribe, or check
> drug interactions, and it does not replace a doctor or pharmacist.

## The two apps

| | [Web](web/) | [Android](mobile/) |
| --- | --- | --- |
| Built with | React, TypeScript, FastAPI, SQLAlchemy | Flutter, Riverpod, SQLite |
| Data lives | On the server you run | Only on the phone |
| Reminders | Web Push, installable as a PWA | Local notifications with alarm sound |
| Gemini key | Set once by whoever runs the server | Each user adds their own in Settings |

The two apps are independent: they do not sync with each other.

## Quick start

```bash
git clone https://github.com/bharathselvas/medimate-ai.git
cd medimate-ai

# Web app on http://127.0.0.1:8000, with a demo account
cp web/backend/.env.example web/backend/.env   # then set JWT_SECRET
./web/run-local.sh

# Android app
cd mobile/frontend && flutter run
```

Details, configuration and tests: [web/README.md](web/README.md) and
[mobile/README.md](mobile/README.md).

## License

[GNU GPL v3](LICENSE). You're free to use, change and share it. If you share a
changed version, you must share its source code under the same licence too.
Built by [@bharathselvas](https://github.com/bharathselvas).
