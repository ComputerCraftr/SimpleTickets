#!/bin/sh
set -eu
exec python3 "$(dirname "$0")/init_upstream_pki.py" "$@"
