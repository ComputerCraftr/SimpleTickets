#!/usr/bin/env bash
# Run from the repository root, after npm --prefix frontend ci.
set -euo pipefail
tools=frontend/node_modules/.bin
npm --prefix frontend run lint
npm --prefix frontend run format:check
"$tools/prettier" --check .*.json .vscode/settings.json .vscode/extensions.json frontend/eslint.config.js config/nginx/encoding.js
files() { git ls-files -co --exclude-standard -z -- "$@"; }
files '*.md' | xargs -0 "$tools/markdownlint-cli2"
files '*.yaml' '*.yml' | xargs -0 yamllint --strict
files '*.sh' .githooks/commit-msg | xargs -0 shellcheck
files 'Dockerfile*' | xargs -0 hadolint --failure-threshold warning
files '*.py' '*.pyi' | xargs -0 ruff check
files '*.py' '*.pyi' | xargs -0 ruff format --check
files '*.py' '*.pyi' | xargs -0 mypy --strict
hlint --ignore-suggestions src app test
fourmolu --mode check src app test
# Syntax-aware formatters own indentation for language-specific continuations.
files | xargs -0 "${EDITORCONFIG_CHECKER:-$tools/ec}" -disable-indent-size -exclude '(^|/)(package-lock.json|stack.yaml.lock|favicon.ico)$'
docker compose --env-file .env.example -f docker-compose.dev.yml config --quiet
ADMIN_NETWORK=192.0.2.0/24 POSTGRES_PASSWORD=ci-only-db SIMPLETICKETS_APP_DB_PASSWORD=ci-only-app YESOD_ADMIN_PASSWORD=ci-only-admin docker compose --env-file .env.example -f docker-compose.prod.yml config --quiet
python3 -m unittest discover -s scripts
scripts/check-nginx.sh
python3 scripts/check-nginx-traffic.py
