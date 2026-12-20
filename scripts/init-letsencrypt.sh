#!/usr/bin/env bash
# Obtain a certificate using Certbot's standalone HTTP-01 listener.
set -euo pipefail

COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.prod.yml}"
DOMAIN_NAME="${DOMAIN_NAME:?Set DOMAIN_NAME (e.g. tickets.example.org)}"
CERTBOT_EMAIL="${CERTBOT_EMAIL:?Set CERTBOT_EMAIL (e.g. ops@example.org)}"
CERTBOT_STAGING="${CERTBOT_STAGING:-0}"
RSA_KEY_SIZE="${RSA_KEY_SIZE:-4096}"
APP_HTTP_PORT="${APP_HTTP_PORT:-80}"

# NGINX template substitution and the certificate path require a DNS hostname.
if [[ ${#DOMAIN_NAME} -gt 253 || ! $DOMAIN_NAME =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$ ]]; then
    echo "DOMAIN_NAME must be a valid fully qualified DNS hostname." >&2
    exit 1
fi
if [[ ! $CERTBOT_EMAIL =~ ^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$ ]]; then
    echo "CERTBOT_EMAIL must be a valid email address." >&2
    exit 1
fi
if [[ $CERTBOT_STAGING != 0 && $CERTBOT_STAGING != 1 ]] ||
   [[ $RSA_KEY_SIZE != 2048 && $RSA_KEY_SIZE != 3072 && $RSA_KEY_SIZE != 4096 ]] ||
   [[ ! $APP_HTTP_PORT =~ ^[0-9]+$ ]] ||
   (( APP_HTTP_PORT < 1 || APP_HTTP_PORT > 65535 )); then
    echo "Invalid staging flag, RSA key size or HTTP port." >&2
    exit 1
fi
export DOMAIN_NAME

# The standalone listener must be reachable on external port 80. If another
# service occupies the port, Docker fails without stopping that service.
staging=()
if [[ $CERTBOT_STAGING == 1 ]]; then
    staging=(--staging)
fi

docker compose -f "$COMPOSE_FILE" run --rm --no-deps --entrypoint certbot \
    -p "$APP_HTTP_PORT:80" certbot certonly --standalone \
    "${staging[@]}" --email "$CERTBOT_EMAIL" -d "$DOMAIN_NAME" \
    --rsa-key-size "$RSA_KEY_SIZE" --agree-tos --no-eff-email --non-interactive --keep-until-expiring

# Generate parameters only if absent. Keep existing certificates and keys intact.
docker compose -f "$COMPOSE_FILE" run --rm --no-deps --entrypoint sh certbot -c '
    set -eu
    if [ ! -s /etc/nginx/certs/dhparam.pem ]; then
        command -v openssl >/dev/null
        umask 077
        openssl dhparam -out /etc/nginx/certs/dhparam.pem.tmp 2048
        mv /etc/nginx/certs/dhparam.pem.tmp /etc/nginx/certs/dhparam.pem
    fi
'
echo "Certificate ready. Start or reload the production NGINX service."
