# SimpleTickets

An accessible, full-stack support ticket management and daily ticket-statistics platform built with **Haskell / Yesod**, **PostgreSQL 19**, **Vue 3**, **Vite 8**, **Tailwind CSS v4**, and **Vitest 5 + Axe** WCAG accessibility testing.

## Stack Versions

| Layer | Technology | Target Version |
| :--- | :--- | :--- |
| **Backend** | Haskell GHC / Stackage / Yesod | GHC `9.10.3`, Stackage `lts-24.72`, Yesod `1.6.29+`, Persistent `2.17+` |
| **Database** | PostgreSQL | PostgreSQL `19` (`postgres:19-alpine`) with GIN full-text & calendar indexes |
| **Frontend** | Vue + Vite + TypeScript + Tailwind CSS | Vue `3.5`, Vite `8.4`, Tailwind CSS `4.3` (`@tailwindcss/vite`) |
| **Testing** | Vitest + `vitest-axe` + Hspec / `yesod-test` | Vitest `5.1`, `axe-core` WCAG Light & Dark audits, Hspec API specs |
| **Proxy** | Nginx | `nginx:alpine` hardened per CIS NGINX Benchmark v3.1.0 |
| **Git** | Conventional Commits | v1.0.0 enforced via `.githooks/commit-msg` |

## Features

- **Core Ticketing CRUD & Search**: Create, view, update, reply/add internal notes, tag, and delete support tickets.
- **PostgreSQL Full-Text Search**: GIN `tsvector` indexes (`sql/postgres_indexes.sql`) over ticket subjects and thread bodies with an optional toggle to include system event threads.
- **Ticket Statistics Calendar**: Responsive multi-month calendar grid displaying daily ticket counts, open/resolved/high-priority indicators, period KPIs (average response/resolution time, busiest day), and one-click drill-down into any day's tickets.
- **WCAG Accessible Light & Dark UI**: Semantic landmarks, skip link, keyboard-navigable calendar and controls, DOMPurify HTML sanitization for ticket bodies, and automated `vitest-axe` Light/Dark mode verification.

## Quick Start (Docker)

### Development Stack

```bash
docker compose -f docker-compose.dev.yml up --build
```

The app is served behind Nginx on `http://localhost` (set `APP_PORT=8080` to override port 80).

### Production Stack

```bash
docker compose -f docker-compose.prod.yml up --build -d
```

## Frontend Development & WCAG Testing (Local Node)

```bash
cd frontend
npm ci
npm run typecheck
npm test        # Runs Vitest 5 + vitest-axe Light/Dark WCAG audits
npm run build   # Builds production bundle into ../static/dist/
npm run dev     # Starts Vite dev server on :5173 proxying /api -> :3000
```

## Backend Tests (Docker + PostgreSQL 19)

```bash
docker compose -f docker-compose.dev.yml up -d db
docker compose -f docker-compose.dev.yml exec db createdb -U simple_tickets simple_tickets_test || true
docker compose -f docker-compose.dev.yml run --rm \
  -e YESOD_PGHOST=db \
  -e YESOD_PGUSER=simple_tickets \
  -e YESOD_PGPASS=secure_password \
  -e YESOD_TEST_PGDATABASE=simple_tickets_test \
  web stack test
```

## REST API Endpoints

| Method | Path | Description |
| :--- | :--- | :--- |
| `GET` | `/api/health` | Service and PostgreSQL health check |
| `GET` | `/api/meta` | Lookup lists (statuses, priorities, types, sources, inboxes, thread types, agents, customers, companies) |
| `GET` | `/api/tickets` | Paginated search (`ticketId`, `subject`, `body`, `statusId`, `priorityId`, `inboxId`, `date`, `includeAllThreads`, `page`, `perPage`) |
| `POST` | `/api/tickets` | Create a ticket with tags and initial message thread |
| `GET` | `/api/tickets/:id` | Load ticket metadata, tags, chronological threads, and attachments |
| `PATCH` | `/api/tickets/:id` | Update ticket fields/tags (records `EventInfo` thread on status change) |
| `DELETE` | `/api/tickets/:id` | Delete a ticket and its dependent threads/tags/attachments |
| `POST` | `/api/tickets/:id/threads` | Append a reply (`Message`) or internal `Note` thread |
| `GET` | `/api/stats/calendar` | Daily ticket volume & KPI statistics for `[start, end]` |
| `GET`/`POST` | `/api/customers` | List or create customers |
| `GET`/`POST` | `/api/companies` | List or create companies |

## Conventional Commits v1.0.0

Enable the repository commit-message hook once per clone:

```bash
git config core.hooksPath .githooks
```

All commits must follow `<type>[optional (scope)][!]: <description>` (e.g., `feat(calendar): add daily ticket drill-down`).
