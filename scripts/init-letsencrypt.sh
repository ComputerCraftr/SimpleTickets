#!/bin/sh
set -eu
exec python3 "$(dirname "$0")/init_letsencrypt.py" "$@"
