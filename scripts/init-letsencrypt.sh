#!/usr/bin/env bash
# ============================================================================
# Bootstrap Let's Encrypt TLS certificates + CIS 4.1.6 DH params for Nginx
# ============================================================================
set -euo pipefail

COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.prod.yml}"
DOMAIN_NAME="${DOMAIN_NAME:?Set DOMAIN_NAME (e.g. tickets.example.org)}"
CERTBOT_EMAIL="${CERTBOT_EMAIL:?Set CERTBOT_EMAIL (e.g. ops@example.org)}"
CERTBOT_STAGING="${CERTBOT_STAGING:-0}"
RSA_KEY_SIZE="${RSA_KEY_SIZE:-4096}"

echo "==> Ensuring 2048-bit Diffie-Hellman parameters (CIS 4.1.6)..."
docker compose -f "${COMPOSE_FILE}" run --rm --entrypoint sh certbot -c "
    if [ ! -f /etc/nginx/certs/dhparam.pem ]; then
        apk add --no-cache openssl >/dev/null 2>&1 || true
        mkdir -p /etc/nginx/certs
        openssl dhparam -out /etc/nginx/certs/dhparam.pem 2048
    fi
"

echo "==> Creating temporary bootstrap certificate for ${DOMAIN_NAME}..."
docker compose -f "${COMPOSE_FILE}" run --rm --entrypoint sh certbot -c "
    mkdir -p /etc/letsencrypt/live/${DOMAIN_NAME}
    if [ ! -f /etc/letsencrypt/live/${DOMAIN_NAME}/fullchain.pem ]; then
        openssl req -x509 -nodes -newkey rsa:2048 -days 1 \
            -keyout /etc/letsencrypt/live/${DOMAIN_NAME}/privkey.pem \
            -out /etc/letsencrypt/live/${DOMAIN_NAME}/fullchain.pem \
            -subj '/CN=${DOMAIN_NAME}'
        cp /etc/letsencrypt/live/${DOMAIN_NAME}/fullchain.pem \
            /etc/letsencrypt/live/${DOMAIN_NAME}/chain.pem
    fi
"

echo "==> Starting production Nginx for ACME HTTP-01 challenge..."
docker compose -f "${COMPOSE_FILE}" up -d nginx

echo "==> Removing temporary bootstrap certificate..."
docker compose -f "${COMPOSE_FILE}" run --rm --entrypoint sh certbot -c "
    rm -rf /etc/letsencrypt/live/${DOMAIN_NAME} \
           /etc/letsencrypt/archive/${DOMAIN_NAME} \
           /etc/letsencrypt/renewal/${DOMAIN_NAME}.conf
"

STAGING_FLAG=""
if [ "${CERTBOT_STAGING}" != "0" ]; then
    STAGING_FLAG="--staging"
    echo "==> Using Let's Encrypt staging server (CERTBOT_STAGING=${CERTBOT_STAGING})..."
fi

echo "==> Requesting Let's Encrypt certificate for ${DOMAIN_NAME}..."
docker compose -f "${COMPOSE_FILE}" run --rm --entrypoint certbot certbot certonly \
    --webroot \
    -w /var/www/certbot \
    ${STAGING_FLAG} \
    --email "${CERTBOT_EMAIL}" \
    -d "${DOMAIN_NAME}" \
    --rsa-key-size "${RSA_KEY_SIZE}" \
    --agree-tos \
    --no-eff-email \
    --force-renewal

echo "==> Reloading Nginx with live Let's Encrypt certificate..."
docker compose -f "${COMPOSE_FILE}" exec nginx nginx -s reload
echo "==> Done! Start automatic renewals with: docker compose -f ${COMPOSE_FILE} up -d"
