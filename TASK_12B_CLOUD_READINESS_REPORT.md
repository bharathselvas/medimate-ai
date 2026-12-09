# Task 12B — Cloud Deployment Readiness Report

**Audit date:** 2026-12-09  
**Scope:** Read-only cloud-readiness audit. No application behavior was changed and no service was deployed.

## Executive assessment

MediMate AI is a local-first Flutter client and a single-profile FastAPI service. The backend can bind to a configured host and port, already has an HTTP health route, and has environment settings for its API key and local data paths. It is **not safe to expose on the public Internet today**: the API has no authorization, and every health, profile, medication, prescription, chat, knowledge, and safety endpoint is reachable without an identity check. HTTPS, CORS, and a hard-to-guess URL do not fix that.

For a low-volume, single-person demonstration, SQLite and Chroma can remain if they live on the **same host-attached persistent disk**, the service runs as one instance, and backups cover the database, vectors, and uploaded images together. Before a phone can reach a public cloud endpoint, implement accountless device pairing and apply authentication to every data route. Until then, keep access on a private network/VPN and use synthetic data.

## 1. Current architecture and backend configuration

```text
Flutter Android app
    └── JSON/multipart HTTP → FastAPI /api/v1
                               ├── SQLAlchemy → SQLite file
                               ├── Chroma PersistentClient → local vector files
                               ├── filesystem → prescription image files
                               ├── Google Gemini → generation, extraction, embeddings
                               └── NLM RxNorm → medication/allergy terminology lookup
```

The backend and app currently assume a local development environment; there is no container or cloud deployment configuration.

### Host, port, URL, and startup

- `backend/app/config.py` defines `API_HOST=127.0.0.1` and `API_PORT=8000` defaults. `backend/app/main.py` uses these settings when started with `python -m app.main`; both values are configurable through the environment. In a container, set `API_HOST=0.0.0.0` so the process listens on the container interface, then expose it only to a reverse proxy/firewall—not directly to the public Internet.
- The documented startup is `alembic upgrade head` followed by `python -m app.main` (`backend/README.md` and root `README.md`). `APP_ENV=development` enables Uvicorn reload in that entry point; set `APP_ENV=production` for a deployment. A direct `uvicorn app.main:app` command does not automatically use `API_HOST`/`API_PORT`; pass those arguments explicitly if using the CLI.
- Backend settings are loaded by Pydantic Settings from environment variables and a working-directory-relative `.env`. Relevant supported settings:

  `APP_NAME`, `APP_ENV`, `API_HOST`, `API_PORT`, `DATABASE_URL`, `DATA_DIRECTORY`, `CORS_ORIGINS`, `GEMINI_API_KEY`, `GEMINI_MODEL`, `GEMINI_EMBEDDING_MODEL`, `GEMINI_REQUEST_TIMEOUT_SECONDS`, `RXNORM_API_BASE_URL`, `RXNORM_API_TIMEOUT_SECONDS`, `CHAT_RATE_LIMIT_REQUESTS_PER_MINUTE`, `KNOWLEDGE_CHUNK_SIZE`, `KNOWLEDGE_CHUNK_OVERLAP`, `KNOWLEDGE_EMBEDDING_BATCH_SIZE`, `KNOWLEDGE_MAX_DOCUMENT_BYTES`, `KNOWLEDGE_RETRIEVAL_TOP_K`, and `KNOWLEDGE_RETRIEVAL_MIN_SIMILARITY`.

- `backend/.env.example` contains local development values. In particular, its host is loopback-only and its CORS list contains development origins. Do not copy these settings unchanged into a cloud deployment.
- The app checks `/health`, but that endpoint only returns a static application status. It does **not** check database connectivity, migration level, Chroma availability, writable storage, or Gemini availability; treat it as a liveness check, not a complete readiness check.

### Existing localhost and hardcoded URL references

| Location | Current value/use |
|---|---|
| `backend/app/config.py` | Backend bind default `127.0.0.1:8000` |
| `backend/.env.example` | `API_HOST=127.0.0.1`; development CORS origins use `localhost` and `127.0.0.1` |
| `frontend/lib/core/config/app_config.dart` | Compile-time `API_BASE_URL` override; default Android emulator URL `http://10.0.2.2:8000/api/v1`; other platforms default to `http://127.0.0.1:8000/api/v1` |
| `frontend/lib/core/network/dio_provider.dart` | Supplies `AppConfig.apiBaseUrl` to Dio |
| `backend/app/services/drug_data_providers.py` | NLM/RxNorm service and documentation URLs are fixed external HTTPS endpoints; the RxNorm API base itself is also configurable as `RXNORM_API_BASE_URL` |
| Root and backend READMEs | Local development examples, curl commands, Swagger URLs and ADB-reverse instructions use localhost/loopback |

The root README already documents `--dart-define=API_BASE_URL=...` for emulator and USB development. `API_BASE_URL` is a **build-time** value; there are no separate Android product flavors or automatic development/production URL selection. For a production build, supply an HTTPS URL explicitly. The URL is configuration, not a secret.

## 2. Database and persistent storage

| Data | Current path | Configuration |
|---|---|---|
| SQLite database | `~/.local/share/medimate-ai/medimate.db` by default | `DATABASE_URL`; absolute SQLite URLs are supported |
| Prescription images | `DATA_DIRECTORY/prescriptions/images/` | `DATA_DIRECTORY`; files are created with owner-only permissions |
| Chroma vectors | `DATA_DIRECTORY/knowledge/chroma/` | `DATA_DIRECTORY`; the persistent store creates a private directory |
| Local knowledge input files | `DATA_DIRECTORY/knowledge/incoming/` | `DATA_DIRECTORY` |

`DATA_DIRECTORY` and `DATABASE_URL` are separate settings. The default database URL is computed from the default data directory; changing `DATA_DIRECTORY` alone does **not** relocate SQLite. For deployment, explicitly put both the SQLite file and `DATA_DIRECTORY` under the same persistent mount. Prescription rows store the image’s absolute path, so keep the mount path stable across container replacements.

SQLite, Chroma, and uploaded images all reside on the container’s writable filesystem unless an operator mounts persistent storage. If a container is removed/replaced without such a mount, the following can be lost:

- Profile, allergies, conditions, medications, schedules, dose events, stock history, prescriptions, chat history and the Alembic revision.
- Prescription image files. If the SQLite file survives but images do not, image-based prescription extraction/readback fails.
- Chroma vectors and local knowledge files. If SQLite survives but Chroma does not, the source registry and vectors become inconsistent and retrieval/citations can fail.

The backend does **not** create or migrate the schema automatically at startup. Run `alembic upgrade head` explicitly before serving traffic. Use a one-off migration step against the mounted production volume; back up first and do not run migrations concurrently from multiple replicas. A custom `DATABASE_URL` outside `DATA_DIRECTORY` may also need its parent directory created and made writable before the process starts.

SQLite plus Chroma is reasonable initially for one user and low write volume on one host. It is not a multi-replica architecture: use one application instance and a local attached block volume, not an ephemeral filesystem, shared network filesystem, or several containers writing to the same files.

## 3. Security and privacy

### Authorization inventory

There are no authentication/authorization dependencies or global authorization middleware. Route dependencies found in the API are database/service dependencies; the chat endpoint has an in-process rate limiter, which is not authentication. **All routes below are unauthenticated**, including destructive and data-exporting operations:

- `/health` (`GET`); FastAPI `/docs`, `/openapi.json`, and `/redoc` are also enabled by default.
- `/api/v1/profile` (`GET`, `PUT`); `/profile/allergies` and `/profile/conditions` (`GET`, `POST`); each record path supports `PUT` and `DELETE`.
- `/api/v1/medications` (`GET`, `POST`); medication item (`GET`, `PUT`), status (`PATCH`), schedules (`GET`, `POST`), stock (`GET`), stock settings (`PUT`), and stock transactions (`GET`, `POST`).
- `/api/v1/schedules/{schedule_id}` (`GET`, `PUT`, `DELETE`) and its status path (`PATCH`).
- `/api/v1/dose-events` (`GET`), `/generate` (`POST`), `/today` (`GET`), event item (`GET`), and event status (`PATCH`).
- `/api/v1/stock/low` (`GET`).
- `/api/v1/prescriptions` (`GET`, `POST`), prescription item (`GET`), and `extract`, `confirm`, `reject` (`POST`) plus item review (`PUT`).
- `/api/v1/chat/sessions` (`GET`, `POST`), session item (`GET`, `DELETE`), and session messages (`GET`, `POST`).
- `/api/v1/knowledge/documents` (`GET`), `/ingest` (`POST`), and document item (`GET`, `DELETE`).
- `/api/v1/safety/assessment`, `/identities/lookup`, `/interactions`, and `/providers` (`GET`); medication identity-resolution path (`GET`, `POST`).

Because this is a single-profile product, missing authorization is especially consequential: any network client that reaches it can read or change the same person’s entire profile. CORS is not an access-control mechanism; native Flutter clients are not protected by browser CORS.

### CORS, secrets, and build contexts

- `CORS_ORIGINS` is configurable and defaults to an empty list. The middleware allows credentials and uses wildcard methods/headers **only for configured origins**, not wildcard origins. Set exact browser origins if Flutter Web is used; native Android does not need CORS.
- `GEMINI_API_KEY` is a backend `SecretStr`, and the Flutter source uses only `API_BASE_URL`. A scan of 57 Flutter source/config files and the existing arm64 APK found no Gemini-format key and no packaged `.env` file. Keep Gemini credentials in a cloud secret store/runtime injection, never in `--dart-define`, Flutter assets, Gradle properties committed to source, or the APK.
- Chat requests sent to Gemini can include the current message and conversation history. Depending on the message intent, backend context can include a derived age, timezone, medication names/generic names/ingredients/strength/dosage/route/frequency/instructions/status, recorded allergies and reactions/severity, condition names/notes, recent dose records, and stock balances. Retrieved knowledge text may also be included.
- Prescription image bytes are sent to Gemini when extraction is explicitly requested. Knowledge-source text is sent for embedding; relevant retrieved text is included in chat prompts. These are server-side integrations, but they still require privacy disclosure, consent and retention review.
- RxNorm is another external data flow: the backend sends medicine names and recorded allergy descriptions for terminology lookup. The README says it does not send user identifiers or profile details to RxNorm.
- `backend/.gitignore` ignores `.env`, `.venv`, and `*.db`. The existing `backend/.env` has mode `0600`; its contents were not read. Prescription images are stored outside the project by default, but there is no ignore rule for a custom project-local `DATA_DIRECTORY`. This workspace has no Git metadata, so actual tracked-file status cannot be verified.
- There is **no `.dockerignore`** at the project or backend level and no Dockerfile. `.gitignore` does not filter Docker build contexts. A future build context could therefore contain `backend/.env`, local databases, `.venv`, or storage files if placed under that context. Add a context-appropriate `.dockerignore` before the first image build; keep runtime secrets and persistent data outside the build context.

### Accountless device-pairing recommendation

Do not expose the current API publicly. For the intended single-person product, use owner-controlled **device pairing**, not user accounts or passwords:

1. An operator generates a high-entropy, short-lived, single-use pairing code/QR out of band. Do not bake it into the APK or put it in a URL query string.
2. The Android app creates a device key in Android Keystore and proves possession while exchanging the code over HTTPS.
3. The server atomically consumes the code, registers a device-specific credential, and returns a revocable token. Store only a token hash server-side; store the device credential securely on Android.
4. Require the credential on every health-data API route; support device revocation and re-pairing. Keep pairing closed except during an explicit owner-authorized pairing window.
5. Protect bootstrap/revocation with an operator-only channel, rate-limit pairing attempts, and ensure logs never include pairing codes or tokens.

Until that exists, a private VPN/firewall-restricted demo is safer than a public endpoint, but it does not provide the requested “any phone” experience without enrolling that phone in the private network.

## 4. Android application configuration and network security

- The only runtime API base URL setting is `API_BASE_URL` in `frontend/lib/core/config/app_config.dart`. It is passed to Dio in `frontend/lib/core/network/dio_provider.dart`.
- Use separate build invocations (or add explicit flavors later): a development build can use the emulator URL; a release build must receive the production HTTPS URL. The current fallback is local-only and will not work on a phone outside the developer’s network.
- The main Android manifest declares `INTERNET`. The debug manifest sets `usesCleartextTraffic="true"` for local development; the merged release manifest does not enable cleartext. Production must use HTTPS. Do not ship a debug APK.
- `frontend/android/app/build.gradle.kts` has no product flavors, and its release signing configuration currently uses the debug signing key. Production distribution is blocked until a protected release-signing configuration and key-management process are established.
- The checked Flutter source/config and existing APK contain no Gemini-format key or `.env`. Keep only the public API URL in build configuration; backend credentials stay server-side.

## 5. Deployment readiness and blockers

| Area | Current status / blocker |
|---|---|
| Docker image | No Dockerfile, Compose file, or `.dockerignore` |
| Dependencies | `backend/requirements.txt` exists, but includes test dependencies and uses version ranges; no production lockfile was found |
| Startup | `python -m app.main` is available and reads host/port settings; no container entrypoint or deployment service definition |
| Schema | Explicit Alembic migration is required; no deployment migration job exists |
| Health | `/health` exists but reports app status only; no container healthcheck or DB/storage readiness probe |
| Persistence | SQLite, Chroma, and images need one stable writable persistent volume and a tested backup/restore procedure |
| Network security | No API authorization; public exposure is a blocker regardless of TLS/CORS |
| Android | Build-time URL override exists, but no dev/prod flavors; default URLs are loopback; release signing still uses debug keys |
| Scaling | SQLite, local Chroma, in-process locks/cache and chat rate limiter require a single instance; horizontal replicas are not supported |
| Data lifecycle | No documented coordinated backup/restore or full prescription-image deletion/retention policy |

### Exact files likely to change in a future deployment task

This audit makes no such changes.

- Container/runtime: add `backend/Dockerfile`, `backend/.dockerignore` (or root equivalents if building from the repository root), and a Compose/service definition. Update `backend/requirements.txt` or add a runtime lockfile to define reproducible production dependencies.
- Runtime settings and health: `backend/app/config.py`, `backend/app/main.py`, `backend/.env.example`, and `backend/README.md`.
- Pairing/authentication: add backend pairing/authorization dependencies in `backend/app/api/dependencies.py`, protect `backend/app/api/v1/*`, and persist device credentials with an Alembic migration. Add Flutter token handling in `frontend/lib/core/network/dio_provider.dart` and secure device storage, plus pairing UI/API integration.
- Android environments and signing: `frontend/lib/core/config/app_config.dart`, `frontend/android/app/build.gradle.kts`, release signing configuration, and the build/release documentation or CI pipeline.
- Storage/operations: configure `DATABASE_URL` and `DATA_DIRECTORY` together; retain stable absolute image paths. Add backup/restore and retention procedures before storing real health data.

## 6. Recommended deployment architecture

### Student demonstration

Use one small Linux VM/VPS, Docker, and one provider-backed attached block volume mounted at a stable path such as `/srv/medimate-data`. Run one non-root FastAPI container and bind its host port only to loopback behind a TLS reverse proxy such as Caddy. Use a private VPN/firewall restriction while the API lacks pairing authentication, and use synthetic records for the demonstration. This is simpler and safer than Kubernetes or a multi-replica PaaS deployment. It does not yet satisfy public access from arbitrary phones; implement pairing first for that.

For the first deployment, set `DATA_DIRECTORY=/var/lib/medimate` and `DATABASE_URL=sqlite:////var/lib/medimate/medimate.db`, with the same persistent volume mounted at `/var/lib/medimate`. Ensure the container UID owns the mount. Set `API_HOST=0.0.0.0` **inside the container**, but publish the host port only as `127.0.0.1:8000` to the reverse proxy. Expose only HTTPS at the proxy after access control is in place.

### Backups

Back up SQLite, the whole Chroma directory, and prescription images as one coordinated data set. Do not copy only `medimate.db` while the service is writing; use SQLite’s online backup mechanism or stop/quiesce writes before taking a consistent volume/archive snapshot. Encrypt backups, restrict access, set retention, and regularly restore into an isolated environment to verify the database, vector registry/chunks, and image paths together.

### Production beyond a demonstration

Before real users or public Internet access: implement and test device pairing/authentication; add revocation, rate limits and abuse monitoring; configure HTTPS, secrets management, restricted CORS and protected documentation; provision durable encrypted storage and tested backups; define privacy consent, retention/deletion and incident procedures; and replace debug signing with managed release signing. Keep one backend instance unless the storage architecture is deliberately redesigned.

## 7. Step-by-step deployment plan

1. **Resolve the access-control blocker first.** Implement the accountless pairing design and require authorization for all health-data routes. Until then, limit access to a private VPN/firewall.
2. **Choose a region/host and persistent block volume.** Confirm jurisdiction/privacy constraints; mount the disk at a stable path and set ownership for a non-root container user.
3. **Create the container boundary.** Add a minimal, pinned Python runtime image, non-root execution, a `backend/.dockerignore`, and a `/health` container check. Exclude `.env`, databases, virtual environments, uploaded images, Chroma files, and knowledge inputs from the image context.
4. **Configure runtime secrets and paths.** Inject `GEMINI_API_KEY` from the hosting provider’s secret store. Set `APP_ENV=production`, `API_HOST=0.0.0.0`, `API_PORT=8000`, `DATA_DIRECTORY`, `DATABASE_URL`, and only necessary CORS origins. Do not bake runtime settings into the image.
5. **Back up and migrate.** Make a consistent backup, then run `alembic upgrade head` once as a deployment/migration job using the same volume and runtime settings as the service.
6. **Start one service instance.** Do not use multiple replicas or shared network filesystems with SQLite/Chroma. Keep the application port private behind a TLS reverse proxy and firewall.
7. **Build the Android release for the HTTPS URL.** Use a production `API_BASE_URL`; configure release signing separately and verify the resulting APK contains no API credentials.
8. **Verify and rehearse recovery.** Test pairing/revocation, CRUD and upload flows using synthetic records, restart/redeploy persistence, external Gemini availability, backup restore, and loss of network/provider scenarios before using real personal data.

## 8. Future commands (examples only; not run)

The following assume the future Dockerfile has a default command of `python -m app.main`, runs as a non-root user, and has the future `backend/.dockerignore`. They are **not executable against this repository as-is** because those deployment files do not exist. Keep the runtime environment file outside the source/build context with restrictive permissions; populate the Gemini secret through a secret manager rather than putting it in the image.

```bash
# On the cloud host, after the provider has mounted its persistent disk.
# The future non-root image should use the matching UID/GID (example: 10001).
sudo install -d -o 10001 -g 10001 -m 0700 /srv/medimate-data

# Build using backend/ as the Docker context (requires the future files):
docker build -t medimate-api:<version> -f backend/Dockerfile backend

# Run migrations once against the persistent data mount:
docker run --rm \
  --env-file /etc/medimate/medimate.runtime.env \
  --mount type=bind,src=/srv/medimate-data,dst=/var/lib/medimate \
  medimate-api:<version> alembic upgrade head

# Start one private backend instance for a local TLS reverse proxy:
docker run -d --name medimate-api --restart unless-stopped \
  --env-file /etc/medimate/medimate.runtime.env \
  --mount type=bind,src=/srv/medimate-data,dst=/var/lib/medimate \
  -p 127.0.0.1:8000:8000 \
  medimate-api:<version>

# Local-only liveness check; do not make the unauthenticated API public:
curl --fail http://127.0.0.1:8000/health
```

The future runtime environment should include values equivalent to:

```text
APP_ENV=production
API_HOST=0.0.0.0
API_PORT=8000
DATA_DIRECTORY=/var/lib/medimate
DATABASE_URL=sqlite:////var/lib/medimate/medimate.db
```

Set `CORS_ORIGINS` to exact allowed web origins if needed; an Android native app does not require CORS. Inject `GEMINI_API_KEY` separately from the hosting secret store.

Build examples for distinct client endpoints:

```bash
# Development Android emulator
cd frontend
flutter run -d emulator-5554 \
  --dart-define=API_BASE_URL=http://10.0.2.2:8000/api/v1

# Future signed production APK (requires production pairing/auth and signing)
flutter build apk --release \
  --dart-define=API_BASE_URL=https://api.example.com/api/v1
```

## 9. Existing test results

No application files or behavior were changed for this audit. Relevant existing suites were rerun:

- Backend: `pytest -q` — **126 passed**, with two dependency deprecation warnings.
- Flutter: `flutter test` — **96 passed**.
- Flutter source/config and existing arm64 APK scan: no Gemini-format API key and no `.env` file found.

These tests do not verify cloud networking, device pairing (not implemented), deployed persistence, TLS/reverse-proxy behavior, or physical Android-device operation.
