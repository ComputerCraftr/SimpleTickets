#!/bin/sh
# Create a private CA and short-lived client/server identities for local deployment.
set -eu
umask 077

pki_dir=${UPSTREAM_PKI_DIR:-.secrets/upstream}
if [ -e "$pki_dir" ]; then
    echo "PKI directory already exists: $pki_dir" >&2
    echo "Back up and rotate existing identities explicitly." >&2
    exit 1
fi
mkdir -p "$(dirname "$pki_dir")"
mkdir "$pki_dir"
mkdir "$pki_dir/ca" "$pki_dir/proxy" "$pki_dir/sidecar"
openssl req -x509 -newkey rsa:3072 -nodes -days 365 \
    -subj "/CN=SimpleTickets upstream CA" \
    -keyout "$pki_dir/ca/ca.key" -out "$pki_dir/ca/ca.crt" >/dev/null 2>&1
openssl req -newkey rsa:3072 -nodes -subj "/CN=backend.internal" \
    -keyout "$pki_dir/sidecar/server.key" -out "$pki_dir/ca/server.csr" >/dev/null 2>&1
printf '%s\n' 'subjectAltName=DNS:backend.internal' 'extendedKeyUsage=serverAuth' \
    > "$pki_dir/ca/server.ext"
openssl x509 -req -days 90 -in "$pki_dir/ca/server.csr" \
    -CA "$pki_dir/ca/ca.crt" -CAkey "$pki_dir/ca/ca.key" -CAcreateserial \
    -extfile "$pki_dir/ca/server.ext" -out "$pki_dir/sidecar/server.crt" >/dev/null 2>&1
openssl req -newkey rsa:3072 -nodes -subj "/CN=simpletickets-proxy" \
    -keyout "$pki_dir/proxy/client.key" -out "$pki_dir/ca/client.csr" >/dev/null 2>&1
printf '%s\n' 'extendedKeyUsage=clientAuth' > "$pki_dir/ca/client.ext"
openssl x509 -req -days 90 -in "$pki_dir/ca/client.csr" \
    -CA "$pki_dir/ca/ca.crt" -CAkey "$pki_dir/ca/ca.key" -CAserial "$pki_dir/ca/ca.srl" \
    -extfile "$pki_dir/ca/client.ext" -out "$pki_dir/proxy/client.crt" >/dev/null 2>&1
cp "$pki_dir/ca/ca.crt" "$pki_dir/proxy/ca.crt"
cp "$pki_dir/ca/ca.crt" "$pki_dir/sidecar/ca.crt"
echo "Upstream identities created in $pki_dir. Protect the CA key and rotate before 90 days."
