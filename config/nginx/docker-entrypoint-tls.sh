#!/bin/sh
set -eu
umask 077

: "${DOMAIN_NAME:?Set DOMAIN_NAME}"
case "$DOMAIN_NAME" in
    *[!a-zA-Z0-9.-]*|.*|*.|*..*|"")
        echo "DOMAIN_NAME must be a valid DNS hostname" >&2
        exit 1
        ;;
esac
case "$DOMAIN_NAME" in
    *.*) ;;
    *) echo "DOMAIN_NAME must be fully qualified" >&2; exit 1 ;;
esac
old_ifs=$IFS
IFS=.
set -f
# Split the validated hostname into DNS labels.
# shellcheck disable=SC2086
set -- $DOMAIN_NAME
set +f
IFS=$old_ifs
for label do
    case "$label" in
        -*|*-) echo "Invalid DNS label" >&2; exit 1 ;;
    esac
    if [ "${#label}" -gt 63 ]; then
        echo "DNS label is too long" >&2
        exit 1
    fi
done
if [ "${#DOMAIN_NAME}" -gt 253 ]; then
    echo "DOMAIN_NAME is too long" >&2
    exit 1
fi
: "${ADMIN_NETWORK:?Set ADMIN_NETWORK}"
case "$ADMIN_NETWORK" in
    *[!a-fA-F0-9.:/]*|*/0|*/00|*/000)
        echo "Set ADMIN_NETWORK to a trusted IP address or restricted CIDR" >&2
        exit 1
        ;;
esac
export DOMAIN_NAME ADMIN_NETWORK

# Expand only the domain and administrator network, leaving NGINX variables intact.
# shellcheck disable=SC2016
envsubst '${DOMAIN_NAME} ${ADMIN_NETWORK}' < /etc/nginx/nginx.prod.conf.template > /tmp/nginx.conf

# Reload NGINX every 6 hours so renewed Let's Encrypt certificates are picked up cleanly
(
    while :; do
        sleep 6h
        nginx -c /tmp/nginx.conf -s reload || true
    done
) &

exec nginx -c /tmp/nginx.conf -g "daemon off;"
