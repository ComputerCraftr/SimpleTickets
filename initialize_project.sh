#!/usr/bin/env bash
set -euo pipefail
umask 077

# Generate in a new directory. Never grant the template access to the checkout.
destination=${1:-simple-tickets}
mkdir -- "$destination"
docker buildx build --target scaffold --output "type=local,dest=$destination" \
    -f Dockerfile.init .
printf 'Generated the project in %s\n' "$destination"
