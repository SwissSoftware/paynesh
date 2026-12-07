# paynesh POS

Restaurant point-of-sale: Spring Boot backend, PostgreSQL, Flutter UI (web first, Android/iOS later).
Planning lives in `openspec/changes/add-pos-ordering-system/`.

## Layout

| Path | Content |
|---|---|
| `backend/` | Java 21, Spring Boot, Maven, Flyway migrations (`src/main/resources/db/migration`) |
| `app/` | Flutter app (waiter and admin), built for web |
| `deploy/` | Docker Compose files: `docker-compose.dev.yml` (dev database), `docker-compose.yml` (on-site production with HTTPS and backups), `cloud/` (hosted installations of many businesses, `tenant.sh`) |
| `docs/` | API description (`api/openapi.json`), printer setup (`printing.md`), installation and operations (`operations.md`), setup guides per business template: event and restaurant (`event-setup.md`), salon (`salon-setup.md`), counter sales (`counter-setup.md`) |

## Local development

Prerequisites: Java 21 (`.java-version` pins it for jenv), Flutter, and a Docker-compatible runtime
(Docker Desktop or Podman with `docker-compose`).

```sh
# 1. Database
docker-compose -f deploy/docker-compose.dev.yml up -d

# 2. Backend on http://localhost:8081
cd backend && ./mvnw spring-boot:run

# 3. Web UI on http://localhost:5173
cd app && flutter run -d chrome --web-port 5173
```

On macOS, a backend started from IntelliJ may not reach printers in the local network, although IntelliJ has the
"Local Network" permission. Start it from a terminal with `backend/run-local.sh` instead: it opens a debug port
(attach IntelliJ with a "Remote JVM Debug" configuration to `localhost:5005`) and keeps `adb reverse` set for a phone
connected by USB, so the app on the phone reaches the backend as `localhost:8081`.

Backend settings come from environment variables: `POS_DB_URL`, `POS_DB_USER`, `POS_DB_PASSWORD`,
`POS_PORT` (default 8081), `POS_CORS_ALLOWED_ORIGINS` (default `http://localhost:5173`).
The app reads the backend URL from `--dart-define=API_BASE_URL=...` (default `http://localhost:8081`).
Android and iOS builds: see [docs/operations.md](docs/operations.md#mobile-apps) (backend URL and root certificate are
fixed at build time).

## Tests

```sh
cd backend && ./mvnw test   # needs the container runtime (Testcontainers)
cd app && flutter test
```

CI (`.github/workflows/ci.yml`) runs the same tests on every push to `main` and on pull requests, plus a lint step
(`javac -Xlint:all` with warnings as errors, `flutter analyze`) and the backend jar and Flutter web builds.

## Production

The on-site server runs `deploy/docker-compose.yml`: Caddy (HTTPS, serves the web app, proxies `/api` to the
backend), the backend, PostgreSQL, and a daily backup. See [docs/operations.md](docs/operations.md).

Hosted installations (one backend and database per business on a shared server, one subdomain each) run from
`deploy/cloud/` and are managed with `deploy/cloud/tenant.sh`. See [docs/cloud-operations.md](docs/cloud-operations.md).

## API

The backend serves its OpenAPI document at `http://localhost:8081/v3/api-docs`. `OpenApiTest` validates it on
every test run and writes it to `backend/target/openapi.json`; a copy is kept in `docs/api/openapi.json`.

## First login

On an empty database the backend creates the user `admin` and prints a one-time PIN to its log once.
Log in and set a new PIN for `admin` in the staff management screen.
