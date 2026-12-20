#!/usr/bin/env bash
# Prove image permissions independently of the read-only Compose overlay.
set -euo pipefail
image=${1:?Pass a built web image}
docker run --rm --network none --entrypoint sh "$image" -ec '
    test "$(id -un)" = www-data
    test "$(id -g)" = 33
    test "$(stat -c %u:%g:%a /app/bin/simple-tickets)" = 0:33:550
    test "$(stat -c %u:%g:%a /app/static/dist/index.html)" = 0:33:440
    test ! -e /app/src
    test ! -e /app/config
    test ! -e /app/.env
    test ! -r /etc/shadow
    test -z "$(find /app -writable -print -quit)"
    test "$(stat -c %u:%g:%a /var/lib/simpletickets)" = 33:33:700
    test -w /var/lib/simpletickets
'

name="simpletickets-runtime-$(openssl rand -hex 8)"
cleanup() {
    if [[ $? != 0 ]]; then docker logs --tail 12 "$name" >&2 || true; fi
    docker rm -fv "$name" "$name-db" >/dev/null 2>&1 || true
    docker volume rm "$name-key" >/dev/null
    docker network rm "$name" >/dev/null
}
docker network create --internal "$name" >/dev/null
docker volume create "$name-key" >/dev/null
trap cleanup EXIT
YESOD_PGPASS=$(openssl rand -hex 24)
YESOD_ADMIN_PASSWORD=$(openssl rand -hex 24)
export YESOD_PGPASS YESOD_ADMIN_PASSWORD
docker run -d --name "$name-db" --network "$name" --network-alias db \
    -e POSTGRES_DB=simple_tickets -e POSTGRES_USER=simple_tickets \
    -e POSTGRES_PASSWORD="$YESOD_PGPASS" postgres:19-alpine >/dev/null
for attempt in {1..60}; do
    if docker exec "$name-db" pg_isready -h 127.0.0.1 -U simple_tickets >/dev/null; then break; fi
    if [[ $attempt == 60 ]]; then exit 1; fi
    sleep 1
done

start_web() {
    docker run -d --name "$name" --network "$name" --read-only --cap-drop ALL \
        --security-opt no-new-privileges --tmpfs /tmp:rw,noexec,nosuid,nodev,size=32m,mode=1777 \
        -v "$name-key:/var/lib/simpletickets" -e YESOD_PGHOST=db -e YESOD_PGPASS \
        -e YESOD_ADMIN_EMAIL=admin@example.test -e YESOD_ADMIN_PASSWORD "$image" >/dev/null
    for attempt in {1..60}; do
        if docker exec "$name" curl -fsS http://127.0.0.1:3000/api/health >/dev/null 2>&1; then
            docker exec "$name" sh -ec '
                test "$(stat -c %u:%g:%a "$YESOD_SESSION_KEY_FILE")" = 33:33:600
                grep -Eq "^CapEff:[[:space:]]+0+$" /proc/1/status
                grep -Eq "^NoNewPrivs:[[:space:]]+1$" /proc/1/status
                curl -fsS http://127.0.0.1:3000/login | grep -q csrf-header
                sha256sum "$YESOD_SESSION_KEY_FILE"
            '
            return
        fi
        if [[ $(docker inspect -f '{{.State.Running}}' "$name") != true ]]; then break; fi
        sleep 1
    done
    docker logs "$name" >&2
    return 1
}
initial=$(start_web)
docker rm -f "$name" >/dev/null
replacement=$(start_web)
test -n "$initial"
test "$initial" = "$replacement"
echo "Verified www-data, immutable application files, restricted capabilities and persistent session key"
