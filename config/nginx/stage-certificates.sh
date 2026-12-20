#!/bin/sh
set -eu
: "${DOMAIN_NAME:?Set DOMAIN_NAME}"

stage_file() {
    source_file=$1
    dest_file=$2
    cp -L "$source_file" "${dest_file}.tmp"
    chown 101:101 "${dest_file}.tmp"
    chmod 400 "${dest_file}.tmp"
    mv -f "${dest_file}.tmp" "$dest_file"
}

mkdir -p /staged/public /staged/proxy /staged/sidecar
chown 101:101 /staged/public /staged/proxy /staged/sidecar
chmod 700 /staged/public /staged/proxy /staged/sidecar
for file in fullchain.pem privkey.pem chain.pem; do
    stage_file "/etc/letsencrypt/live/$DOMAIN_NAME/$file" "/staged/public/$file"
done
stage_file /etc/nginx/certs/dhparam.pem /staged/public/dhparam.pem
for file in ca.crt client.crt client.key; do stage_file "/input/proxy/$file" "/staged/proxy/$file"; done
for file in ca.crt server.crt server.key; do stage_file "/input/sidecar/$file" "/staged/sidecar/$file"; done
