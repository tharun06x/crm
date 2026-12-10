#!/bin/bash
# Runs inside the frappe/bench container (see docker-compose.yml).
# First run: creates the bench, installs CRM, builds assets, creates the site.
# Later runs: skip straight to starting the bench.
set -euo pipefail

: "${SITE_NAME:?SITE_NAME is required}"
: "${MYSQL_ROOT_PASSWORD:?MYSQL_ROOT_PASSWORD is required}"
: "${ADMIN_PASSWORD:?ADMIN_PASSWORD is required}"
: "${FRAPPE_BRANCH:=develop}"
: "${CRM_REPO:=https://github.com/tharun06x/crm}"
: "${CRM_BRANCH:=develop}"
: "${DEVELOPER_MODE:=0}"
: "${MUTE_EMAILS:=1}"

# MariaDB 11.4+ clients require TLS by default. The bundled MariaDB has no TLS.
if [ ! -e "$HOME/.my.cnf" ]; then
    printf '[client]\nskip-ssl\n' > "$HOME/.my.cnf"
fi

cd /home/frappe

if [ ! -d frappe-bench/apps/frappe ]; then
    # CRM's pyproject pins Frappe >=16.63, so the Frappe branch must match the CRM branch:
    #   CRM develop -> FRAPPE_BRANCH=develop, CRM main -> FRAPPE_BRANCH=version-16.
    echo "==> Initialising bench on Frappe $FRAPPE_BRANCH (first run, this takes a while)"
    bench init --skip-redis-config-generation frappe-bench --version "$FRAPPE_BRANCH"
    cd frappe-bench

    # Point the bench at the compose services instead of localhost.
    bench set-mariadb-host mariadb
    bench set-redis-cache-host redis://redis:6379
    bench set-redis-queue-host redis://redis:6379
    bench set-redis-socketio-host redis://redis:6379

    # Remove the redis and watch processes from the Procfile (Redis runs in its own container).
    sed -i '/redis/d;/watch/d' ./Procfile

    echo "==> Fetching CRM from $CRM_REPO ($CRM_BRANCH)"
    bench get-app "$CRM_REPO" --branch "$CRM_BRANCH"
else
    cd frappe-bench
fi

if [ ! -f "sites/$SITE_NAME/site_config.json" ]; then
    echo "==> Creating site $SITE_NAME"
    bench new-site "$SITE_NAME" \
        --mariadb-root-password "$MYSQL_ROOT_PASSWORD" \
        --admin-password "$ADMIN_PASSWORD" \
        --no-mariadb-socket

    bench --site "$SITE_NAME" install-app crm
    bench --site "$SITE_NAME" set-config host_name "https://$SITE_NAME"
    bench --site "$SITE_NAME" set-config developer_mode "$DEVELOPER_MODE"
    bench --site "$SITE_NAME" set-config mute_emails "$MUTE_EMAILS"
    bench use "$SITE_NAME"

    echo "==> Building CRM frontend assets"
    bench build --app crm
fi

echo "==> Starting bench"
exec bench start
