# Contributing to SimpleTickets

Thank you for contributing to SimpleTickets. Please follow these conventions so commits, code formatting, accessibility, and security remain consistent across the codebase.

## Conventional Commits v1.0.0

All commits **must** follow [Conventional Commits v1.0.0](https://www.conventionalcommits.org/en/v1.0.0/):

```text
<type>[optional (scope)][!]: <description>

[optional body]

[optional footer(s)]
```

### Enable the repository hooks

Use Python 3 and the Node version used by CI. Run these commands once after cloning.

```bash
npm --prefix frontend ci
git config core.hooksPath .githooks
```

The pre-commit hook checks staged frontend scripts, Vue components and styles, HTML and JSON with the applicable ESLint and Prettier checks. It copies the staged project into a temporary folder so type information and formatting reflect the commit, including partial stages. It uses installed dependencies and leaves both your files and index unchanged. Fix failures and stage the intended changes again. The separate commit-msg hook checks Conventional Commits. CI remains authoritative for full lint, type, build, test and deployment checks.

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
build(haskell)!: upgrade to GHC 9.10.3, LTS 24.73, and rename to simple-tickets

BREAKING CHANGE: Package renamed from my-yesod-project to simple-tickets.
```

### Common Scopes

`api`, `a11y`, `calendar`, `db`, `docker`, `format`, `frontend`, `git`, `haskell`, `readme`, `security`, `tickets`

---

## VS Code

Open the repository root, install the [recommended extensions](.vscode/extensions.json) and run `npm --prefix frontend ci`. Choose the workspace TypeScript version when prompted. Vue (Official) provides language support, ESLint lints from `frontend`, and Prettier alone formats Vue, HTML, and TypeScript. Use SQLTools with lowercase keywords, or set the same keyword casing in DBeaver. SQL format-on-save stays off so opening and saving a released migration cannot restyle it. Use the [workspace settings](.vscode/settings.json) to keep formatter choices consistent with CI.

Put `haskell-language-server-wrapper`, Stack and Fourmolu on the PATH visible to VS Code. Run `haskell-language-server-wrapper --project-ghc-version` in the root to check that the project selects GHC 9.10.3. Use an HLS installation built for that compiler. Restart the Haskell extension after changing toolchains.

## Run the required checks

Use Node.js 26, npm, Docker with Compose v2, Bash, OpenSSL, Git and Python 3.11 or newer. Install the versions in [the Linux CI installer](scripts/install-ci-tools.sh) or their equivalents for your platform. CI uses HLint 3.10, Fourmolu 0.21.1.0, ShellCheck 0.12.0, Hadolint 2.17.0, yamllint 1.38.0, EditorConfig Checker 4.1.0, Ruff 0.17.8 and mypy 2.5.0. The frontend lockfile supplies ESLint, Prettier, markdownlint and the local EditorConfig Checker wrapper. Set `EDITORCONFIG_CHECKER` to use an installed binary.

The deployment and Docker test commands use Python’s standard library. Their shell entry points preserve existing commands. Keep orchestration in Python and pass subprocess arguments as lists. CI checks every tracked Python source and stub with Ruff and strict mypy using [pyproject.toml](pyproject.toml).

Run from the checkout root. The integration test starts an isolated PostgreSQL 19 container, uses generated credentials and removes that container and its temporary volume on exit. Never run the test fixtures against an application database. They clear data between examples.

```bash
npm --prefix frontend ci
scripts/check-quality.sh
npm --prefix frontend run typecheck
npm --prefix frontend test
npm --prefix frontend run build
docker build --target tools -f Dockerfile -t simpletickets-test .
scripts/check-backend.sh simpletickets-test
docker build --target runtime --build-arg BUILD_MODE=dev -f Dockerfile -t simpletickets-dev .
scripts/check-runtime.sh simpletickets-dev
docker build --target runtime --build-arg BUILD_MODE=prod -f Dockerfile -t simpletickets-prod .
scripts/check-runtime.sh simpletickets-prod
python3 scripts/check_deploy.py
python3 scripts/check_compose.py
```

The deployment check runs the explicit provisioning and migration clients against a disposable production database. It checks reruns, rejected schemas and restricted database privileges.

The Compose test requires Docker Compose 2.24.4 or newer for port overrides, curl, and Google Chrome. Run it after `npm --prefix frontend ci` installs Playwright Core. It uses disposable Compose projects with random loopback ports, generated credentials and local test certificates. It runs the actual development and production builds serially, exercises sign-in and navigation in headless Chrome, replaces the frontend using a temporary source copy and verifies NGINX can still serve it when the test web service stops. In production mode it verifies the bootstrap and renewal webroots with a local token, checks authenticated HTTPS traffic through the sidecar, verifies web refuses to start before explicit migration, then checks the app login's PostgreSQL privileges, compares the applied schema with the Persistent model, and verifies a browser-created ticket survives a migration rerun and web restart. Cleanup removes only the test projects and their volumes and local images.

On Linux with `socat`, `ip` and unprivileged `unshare -Urn` available, the Compose test runs Chromium in a private network namespace. A Unix socket relays only the disposable loopback port. This keeps host network changes from interrupting in-flight requests. By default the test checks support before launch and uses host networking when isolation is unavailable. Set `SIMPLETICKETS_BROWSER_ISOLATION=1` to require isolation or `0` to diagnose the host path. A failed browser session always fails the check.

The backend check builds with Stack, runs Hspec and yesod-test, then applies [the SQL index file](sql/postgres_indexes.sql) to the resulting schema with error handling enabled. Run it after changes to handlers, models, migrations, templates or deployment images.

Use `/app/bin/simple-tickets --print-schema-sql` with explicit database settings for a disposable database to generate proposed Persistent DDL. Review generated statements before adding a migration. Production uses the checked-in SQL, not generation on the live database. The Compose test invokes `--check-schema-drift` in a separate disposable process with schema inspection privileges so Persistent can see foreign keys. It checks the web service's restricted account separately.

The runtime test checks file ownership and access without the read-only overlay, then starts the server with the Compose restrictions against disposable PostgreSQL. It checks CSRF bootstrap and the absence of a backend login page, then verifies that a replacement container reuses the private session key.

To generate a separate upstream Yesod scaffold, run `./initialize_project.sh new-directory` from the repository root. BuildKit exports into a new directory without mounting the repository. The upstream scaffold uses its compatible LTS 19.33 snapshot. SimpleTickets itself uses LTS 24.73.

### Fix formatting and lint errors

| Area | Check and repair |
| --- | --- |
| Vue, TypeScript, CSS, JSON and HTML | Run `npm --prefix frontend run lint` and `npm --prefix frontend run format`. Use `npm --prefix frontend run format:check` to verify. ESLint checks Vue and TypeScript. Prettier uses four spaces. |
| Haskell | Run `hlint --ignore-suggestions src app test` and `fourmolu -i src app test`. Warnings and errors fail checks. Suggestions are advisory. |
| Shell, Docker and Python | Run ShellCheck on scripts and the commit hook, Hadolint on each Dockerfile and `ruff format scripts` followed by `ruff check scripts` and `mypy --strict scripts`. Hadolint reports unpinned Debian packages as informational so security updates can be installed. |
| YAML, Markdown and other text | Use two-space YAML indentation. Run `yamllint --strict` with file paths and `frontend/node_modules/.bin/markdownlint-cli2 --fix '*.md' 'docs/*.md'`. EditorConfig Checker checks text hygiene. Language formatters control continuation indentation. |
| Deployment | The quality script validates both Compose files with disposable settings and runs the [proxy checks](docs/CIS.md). Keep real credentials and certificates out of fixtures and logs. |

Review formatting separately from behavioral changes. The quality script reads Git-tracked and unignored new paths. Dependency trees, generated builds, secrets and local caches are ignored. Lockfiles and the binary favicon are excluded from text formatting. Commit lockfile updates with dependency changes.

The ExcelJS overrides pin patched versions of glob, unzipper and uuid. Keep the streaming XLSX test and Compose download checks when updating them. Archiver 7 rejected the input streams produced by ExcelJS 4.4.0 in our worker. Revisit the overrides when ExcelJS updates its dependencies. Run `npm --prefix frontend audit` and `npm --prefix frontend audit --omit=dev` after a clean install.

### Pull request enforcement

[SimpleTickets CI](.github/workflows/quality.yml) runs on pull requests, merge groups and pushes to `main` and `codex/**`. The aggregate **SimpleTickets required** check succeeds only when both quality and backend jobs succeed. The workflow uses read-only repository permissions.

After the first workflow run, a repository administrator must require **SimpleTickets required** in the ruleset for `main`. Verify with a temporary pull request that an unused variable and formatting drift each prevent merging, then remove the violations and confirm both jobs pass. Record the run link and rule evidence. A local test does not verify branch protection.

## Accessibility and authentication

- Exercise keyboard navigation, focus indicators, errors, tables and labels in both themes. Run Vitest and axe against each affected state. Automated tests cover only part of WCAG 2.2 AA.
- Keep the Dark Reader lock, color scheme metadata and JavaScript fallback. Only render archived HTML through `sanitizeTicketHtml` and DOMPurify.
- Exercise the API directly as well as through the interface. Verify that unauthorized operations fail, customers cannot see other tickets or staff notes, and stopping impersonation restores the actor and closes the log.
- For local UI iteration, `npm --prefix frontend run dev` serves Vite on port 5173 and forwards API requests to localhost port 3000. The full Docker stack exposes the proxy instead. Use that stack for session and deployment checks.
