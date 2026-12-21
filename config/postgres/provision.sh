#!/bin/sh
# Bootstrap or rotate credentials separately from applying reviewed SQL.
set -eu

: "${PGUSER:?Set the database bootstrap user}"
: "${PGDATABASE:?Set the database name}"
: "${PGPASSWORD:?Set the database bootstrap password}"
: "${SIMPLETICKETS_APP_DB_PASSWORD:?Set a separate application database password}"
if [ "$PGPASSWORD" = "$SIMPLETICKETS_APP_DB_PASSWORD" ]; then
    echo 'Application and database bootstrap passwords must differ.' >&2
    exit 1
fi
case "$PGUSER" in
    simpletickets_app|simpletickets_schema_owner|simpletickets_deploy)
        echo 'The bootstrap user cannot be an application or schema-owner role.' >&2
        exit 1
        ;;
esac

: "${SIMPLETICKETS_DEPLOY_DB_PASSWORD:?Set a separate deployment password}"
if [ "$SIMPLETICKETS_DEPLOY_DB_PASSWORD" = "$PGPASSWORD" ] ||
    [ "$SIMPLETICKETS_DEPLOY_DB_PASSWORD" = "$SIMPLETICKETS_APP_DB_PASSWORD" ]; then
    echo 'Deployment credentials must be distinct.' >&2
    exit 1
fi
exec psql -X -w -1 -v ON_ERROR_STOP=1 -f /release/config/postgres/provision.sql
