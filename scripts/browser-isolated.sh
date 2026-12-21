#!/usr/bin/env bash
# Run the Compose browser in a private loopback namespace. The caller supplies
# the disposable published port and the original browser command.
set -euo pipefail
port=$1
shift
if [[ ! $port =~ ^[0-9]+$ ]] || ((port < 1 || port > 65535)); then
    echo 'Invalid browser port' >&2
    exit 1
fi
# Probe before starting Node. Never repeat a failed browser session.
if ! command -v socat >/dev/null || ! unshare -Urn ip link set lo up 2>/dev/null; then
    if [[ ${SIMPLETICKETS_BROWSER_ISOLATION:-auto} == 1 ]]; then
        echo 'Browser isolation requires socat, ip and permission to run unshare -Urn' >&2
        exit 1
    fi
    echo 'Browser network namespaces unavailable. Using host networking.' >&2
    exec "$@"
fi
echo 'Running browser checks in a private loopback namespace.' >&2
socket_dir=$(mktemp -d)
export socket_dir port
socat UNIX-LISTEN:"$socket_dir/endpoint",fork TCP4:127.0.0.1:"$port" &
relay=$!
cleanup() {
    kill "$relay" 2>/dev/null || true
    wait "$relay" 2>/dev/null || true
    rm -f "$socket_dir/endpoint"
    rmdir "$socket_dir"
}
trap cleanup EXIT
unshare -Urn bash -ec '
    ip link set lo up
    socat TCP4-LISTEN:"$port",bind=127.0.0.1,reuseaddr,fork UNIX-CONNECT:"$socket_dir/endpoint" &
    relay=$!
    trap "kill $relay 2>/dev/null || true; wait $relay 2>/dev/null || true" EXIT
    "$@"
' bash "$@"
