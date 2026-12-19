# Contributing to SimpleTickets

Thank you for contributing to SimpleTickets. Please follow these conventions so commits, code formatting, accessibility, and security remain consistent across the codebase.

## Conventional Commits v1.0.0

All commits **must** follow [Conventional Commits v1.0.0](https://www.conventionalcommits.org/en/v1.0.0/):

```text
<type>[optional (scope)][!]: <description>

[optional body]

[optional footer(s)]
```

### Enable the Repository Commit Hook

Run once after cloning to enforce commit message formatting locally:

```bash
git config core.hooksPath .githooks
```

### Allowed Types

| Type | Purpose |
| :--- | :--- |
| `feat` | A new user-facing or API feature |
| `fix` | A bug fix |
| `docs` | Documentation-only changes |
| `style` | Code formatting or style changes with no runtime effect (e.g., Prettier) |
| `refactor` | Code restructuring that neither fixes a bug nor adds a feature |
| `perf` | Performance improvements (e.g., PostgreSQL indexes) |
| `test` | Adding or updating automated tests (Vitest/Axe, Hspec) |
| `build` | Build system, Stack/Cabal, Vite, npm, or Docker changes |
| `ci` | CI/CD pipeline configuration |
| `chore` | Routine maintenance and tooling |
| `revert` | Reverts a previous commit |

### Breaking Changes

Indicate breaking changes with `!` after the type/scope and/or a `BREAKING CHANGE:` footer:

```text
build(haskell)!: upgrade to GHC 9.10.3, LTS 24.72, and rename to simple-tickets

BREAKING CHANGE: Package renamed from my-yesod-project to simple-tickets.
```

### Common Scopes

`api`, `a11y`, `calendar`, `db`, `docker`, `format`, `frontend`, `git`, `haskell`, `readme`, `security`, `tickets`

---

## Code Formatting (4-Space Prettier & EditorConfig)

This repository uses consistent **4-space indentation** for TypeScript, Vue, CSS, HTML, JSON, Haskell, and SQL (and 2 spaces for YAML), configured in `.prettierrc.json` and `.editorconfig`.

Before committing frontend changes, run:

```bash
cd frontend
npm run format        # Auto-format all frontend files
npm run format:check  # Verify formatting matches .prettierrc.json
```

---

## WCAG Accessibility & Dark Reader Compatibility

Every UI view and component must meet WCAG 2.2 AA standards in both **Light** and **Dark** mode:

- Keep `<meta name="darkreader-lock" />` and `<meta name="color-scheme" content="light dark" />` intact so browser extensions (such as Dark Reader) do not double-invert colors and break verified contrast ratios.
- Preserve the `<noscript>` fallback linking to `https://www.enable-javascript.com/`.
- Sanitize any untrusted/archived HTML with `sanitizeTicketHtml` (DOMPurify) before using `v-html`.
- Add or update Vitest + `vitest-axe` tests covering both Light and Dark mode for all UI changes:

```bash
cd frontend
npm run typecheck
npm run format:check
npm test
npm run build
```

---

## Backend Testing & Security Checks

Before opening a pull request that touches Haskell, SQL, or Docker/Nginx:

1. Verify zero compiler warnings (`-Wall -fwarn-tabs`) and passing Yesod Hspec tests against PostgreSQL 19:
   ```bash
   docker compose -f docker-compose.dev.yml up -d db
   docker compose -f docker-compose.dev.yml exec -T db createdb -U simple_tickets simple_tickets_test || true
   docker run --rm --network simpletickets_backend \
     -v "$(pwd)":/app -v simpletickets_stack_work:/app/.stack-work \
     -e YESOD_PGHOST=db -e YESOD_PGUSER=simple_tickets -e YESOD_PGPASS=secure_password \
     -e YESOD_TEST_PGDATABASE=simple_tickets_test \
     simpletickets-web:latest stack test
   ```
2. Validate Docker Compose and CIS NGINX Benchmark v3.1.0 configs (`docker compose config --quiet` and `nginx -t`).
