#!/bin/sh
set -eu
umask 077

case "${1:-public}" in
    public)
        source_dir="/etc/letsencrypt/live/${DOMAIN_NAME:?Set DOMAIN_NAME}"
        destination=/staged/public
        set -- fullchain.pem privkey.pem chain.pem
        ;;
    client|server)
        source_dir=/input
        destination=/staged/identity
        set -- ca.crt "$1.crt" "$1.key"
        ;;
    *) exit 1 ;;
esac

chmod 700 "$destination"
chown 101:101 "$destination"
for file do
    test -s "$source_dir/$file"
    cp -L "$source_dir/$file" "$destination/$file.tmp"
    chmod 400 "$destination/$file.tmp"
    chown 101:101 "$destination/$file.tmp"
    mv -f "$destination/$file.tmp" "$destination/$file"
done
