#!/bin/sh
set -eu

: "${DOMAIN_NAME:=localhost}"
export DOMAIN_NAME

envsubst '${DOMAIN_NAME}' < /etc/nginx/nginx.prod.conf.template > /etc/nginx/nginx.conf

# Reload NGINX every 6 hours so renewed Let's Encrypt certificates are picked up cleanly
(
    while :; do
        sleep 6h
        nginx -s reload || true
    done
) &

exec nginx -g "daemon off;"
