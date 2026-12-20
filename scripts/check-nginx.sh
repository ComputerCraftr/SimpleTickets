#!/bin/sh
set -eu
task_dir=$(mktemp -d "$PWD/.nginx-test.XXXXXX")
trap 'rm -r "$task_dir"' EXIT HUP INT TERM
mkdir -p "$task_dir/tls"
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$task_dir/tls/privkey.pem" \
    -out "$task_dir/tls/fullchain.pem" -days 1 -subj /CN=example.org >/dev/null 2>&1
cp "$task_dir/tls/fullchain.pem" "$task_dir/tls/chain.pem"
openssl dhparam -dsaparam -out "$task_dir/tls/dhparam.pem" 2048 >/dev/null 2>&1
UPSTREAM_PKI_DIR="$task_dir/upstream" scripts/init-upstream-pki.sh >/dev/null
# shellcheck disable=SC2016
sed 's/${DOMAIN_NAME}/example.org/g;s|${ADMIN_NETWORK}|192.0.2.0/24|g' config/nginx/nginx.prod.conf.template > "$task_dir/nginx.conf"
# These credentials are disposable test fixtures.
chmod 755 "$task_dir" "$task_dir/tls" "$task_dir/upstream" "$task_dir/upstream/proxy"
chmod 644 "$task_dir/tls/"* "$task_dir/upstream/proxy/"*
docker run --rm --user 101:101 --read-only --cap-drop ALL --security-opt no-new-privileges \
    --tmpfs /tmp:uid=101,gid=101,mode=0700 --entrypoint nginx --add-host web:127.0.0.1 \
    -v "$PWD/config/nginx/nginx.conf:/etc/nginx/nginx.conf:ro" nginx:alpine -t
docker run --rm --user 101:101 --read-only --cap-drop ALL --security-opt no-new-privileges \
    --tmpfs /tmp:uid=101,gid=101,mode=0700 --entrypoint nginx --add-host web:127.0.0.1 \
    -v "$task_dir/nginx.conf:/etc/nginx/nginx.conf:ro" -v "$task_dir/tls:/etc/nginx/tls:ro" \
    -v "$task_dir/upstream/proxy:/etc/nginx/proxy-tls:ro" nginx:alpine -t
