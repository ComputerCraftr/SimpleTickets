#!/bin/sh
set -eu
/bin/sh /stage-certificates.sh
while :; do
    sleep 12h
    if certbot renew --webroot -w /var/www/certbot --quiet; then
        /bin/sh /stage-certificates.sh
    fi
done
