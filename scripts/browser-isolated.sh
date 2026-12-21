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
for command in unshare ip socat; do
    command -v "$command" >/dev/null || { echo "Browser isolation requires $command" >&2; exit 1; }
done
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
