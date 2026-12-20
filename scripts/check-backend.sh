#!/usr/bin/env bash
# Only run the destructive test fixture against this private, disposable cluster.
set -euo pipefail
image=${1:-simpletickets-test}
network="simpletickets-test-$(openssl rand -hex 8)"
db="$network-db"
docker network create "$network" >/dev/null
cleanup() {
    docker rm -fv "$db" >/dev/null 2>&1 || true
    docker network rm "$network" >/dev/null
}
trap cleanup EXIT
export YESOD_PGUSER=simple_tickets YESOD_TEST_PGDATABASE=simple_tickets_test
export YESOD_ADMIN_EMAIL=admin@example.test
YESOD_PGPASS=$(openssl rand -hex 24)
YESOD_ADMIN_PASSWORD=$(openssl rand -hex 24)
export YESOD_PGPASS YESOD_ADMIN_PASSWORD
docker run -d --name "$db" --network "$network" --network-alias db \
    -e POSTGRES_USER="$YESOD_PGUSER" -e POSTGRES_PASSWORD="$YESOD_PGPASS" \
    -e POSTGRES_DB="$YESOD_TEST_PGDATABASE" postgres:19-alpine >/dev/null
for attempt in {1..60}; do
    if docker exec "$db" pg_isready -h 127.0.0.1 -U "$YESOD_PGUSER" -d "$YESOD_TEST_PGDATABASE"; then
        break
    fi
    if [[ $attempt == 60 ]]; then exit 1; fi
    sleep 1
done
# Copy only project inputs. Keep local session keys, credentials and build caches out.
COPYFILE_DISABLE=1 tar -cf - app src test templates config/*.yml config/*.yesodroutes config/*.persistentmodels \
    config/favicon.ico config/robots.txt package.yaml stack.yaml stack.yaml.lock static/.gitkeep sql |
    docker run --rm -i --network "$network" -w /app \
        -e YESOD_PGUSER -e YESOD_PGPASS -e YESOD_TEST_PGDATABASE -e YESOD_PGHOST=db \
        -e YESOD_ADMIN_EMAIL -e YESOD_ADMIN_PASSWORD "$image" \
        sh -ec 'test "$(id -u)" = 33 && tar xf - && stack test --fast'
docker exec -i "$db" psql -v ON_ERROR_STOP=1 -U "$YESOD_PGUSER" -d "$YESOD_TEST_PGDATABASE" \
    < sql/postgres_indexes.sql
