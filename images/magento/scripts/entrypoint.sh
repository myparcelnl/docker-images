#!/usr/bin/env bash
# Start of the php container: install Magento and the plugin, install or upgrade the database, then run php-fpm.
# Each failed step stops the start before the ready marker, so a healthcheck on that marker never passes.
set -euo pipefail

DEFAULT_ADMIN_PASSWORD=admin123
: "${MAGENTO_VERSION:=}"
: "${BASE_URL:=localhost}"
: "${FULL_URL:=https://$BASE_URL}"
: "${ADMIN_USER:=admin}"
: "${ADMIN_PASSWORD:=$DEFAULT_ADMIN_PASSWORD}"
: "${PLUGIN_VERSION:=}"
: "${FIRST_INSTALL_COMMAND:=}"
: "${DB_HOST:=db}"
: "${DB_PORT:=3306}"
: "${DB_NAME:=magento}"
: "${DB_USER:=magento}"
: "${DB_PASSWORD:=magento}"
: "${OPENSEARCH_HOST:=opensearch}"
: "${OPENSEARCH_PORT:=9200}"
FULL_URL="${FULL_URL%/}"

scripts=/usr/local/lib/magento-scripts
# shellcheck source=_helpers.sh
. "$scripts/_helpers.sh"
# shellcheck source=_install.sh
. "$scripts/_install.sh"
# shellcheck source=_plugin.sh
. "$scripts/_plugin.sh"

if [ "$ADMIN_PASSWORD" = "$DEFAULT_ADMIN_PASSWORD" ] && ! is_local_url "$FULL_URL"; then
  fail "FULL_URL $FULL_URL is not a local address, and ADMIN_PASSWORD is the default $DEFAULT_ADMIN_PASSWORD. A tunnel or a public address makes the admin reachable from the internet: set another ADMIN_PASSWORD"
fi

ready_marker=/tmp/magento-ready
# The container file system survives a restart
rm -f "$ready_marker"
cd /var/www/html
# After the cd: it reads the installed version
check_version_pair
# A new volume or bind mount on the Composer cache belongs to root
mkdir -p "$COMPOSER_CACHE_DIR" && chown www-data:www-data "$COMPOSER_CACHE_DIR"

wait_for_mariadb
install_code
# PHP keeps the sessions here, and the Magento code has no var/session
install -d -o www-data -g www-data var/session
install_plugin

if ! database_is_installed; then
  install_magento
else
  install_is_complete \
    || fail "A previous install did not finish. Find the cause in the log of that start. To install again, remove the shop data: docker compose down -v"
  as_www php bin/magento setup:db:status >/dev/null || magento setup:upgrade
  apply_admin_password
fi
set_base_urls
log "> bin/magento cache:flush"
as_www php bin/magento cache:flush >/dev/null

touch "$ready_marker"
log "Magento is ready at $FULL_URL"
# Only the public default password goes in the log
if [ "$ADMIN_PASSWORD" = "$DEFAULT_ADMIN_PASSWORD" ]; then
  log "Admin: $FULL_URL/admin ($ADMIN_USER / $ADMIN_PASSWORD)"
else
  log "Admin: $FULL_URL/admin ($ADMIN_USER / the password in ADMIN_PASSWORD)"
fi
exec php-fpm -F
