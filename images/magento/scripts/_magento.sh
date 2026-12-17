# Install, upgrade and configuration steps of the start sequence. Run in /var/www/html.

INSTALL_MARKER=dev/myparcel_image/install_complete
# admin:user:create stops when the email of the existing user is different
ADMIN_EMAIL=admin@example.com
UPGRADED=0

# Returns 0 when the database has Magento tables. Stops the start when the query fails.
database_is_installed() {
  local tables
  tables="$(db_query "SHOW TABLES LIKE 'core_config_data'")" || fail "Cannot read the database $DB_NAME on $DB_HOST"
  [ -n "$tables" ]
}

seed_module_enabled() {
  as_www php -r '$c = require "app/etc/config.php"; exit(empty($c["modules"]["MyParcelNL_DevSeed"]) ? 1 : 0);'
}

# The plugin install enables all modules, so this runs on every start.
disable_seed_module() {
  if [ "$WITH_SEED" != 1 ] && seed_module_enabled; then
    magento module:disable MyParcelNL_DevSeed
  fi
}

# The same modules that the image build disables. config.php of the image already has them disabled.
disabled_modules() {
  as_www /usr/local/lib/magento-scripts/build/disabled-modules.sh | paste -sd, -
}

install_magento() {
  magento setup:install \
    --db-host="$DB_HOST:$DB_PORT" \
    --db-name="$DB_NAME" \
    --db-user="$DB_USER" \
    --db-password="$DB_PASSWORD" \
    --search-engine=opensearch \
    --opensearch-host="$OPENSEARCH_HOST" \
    --opensearch-port="$OPENSEARCH_PORT" \
    --base-url="$FULL_URL/" \
    --use-rewrites=1 \
    --backend-frontname=admin \
    --admin-user="$ADMIN_USER" \
    --admin-password="$ADMIN_PASSWORD" \
    --admin-email="$ADMIN_EMAIL" \
    --admin-firstname=Admin \
    --admin-lastname=MyParcel \
    --language=en_US \
    --currency=EUR \
    --timezone=Europe/Amsterdam \
    --disable-modules="$(disabled_modules)"
  apply_admin_settings
  seed_orders
  # Last: without it, the next start stops instead of reporting a half-installed shop as ready
  set_config "$INSTALL_MARKER" 1
}

# Stops the start when the query fails: a read error must not look like an unfinished install.
install_is_complete() {
  local marker
  marker="$(db_query "SELECT value FROM core_config_data WHERE scope = 'default' AND scope_id = 0 AND path = '$INSTALL_MARKER'")" \
    || fail "Cannot read the install marker from the database $DB_NAME on $DB_HOST"
  [ "$marker" = 1 ]
}

apply_admin_settings() {
  set_config admin/captcha/enable 0
  set_config customer/captcha/enable 0
  set_config admin/security/password_is_forced 0
  set_config admin/security/password_lifetime 0
  set_config admin/security/session_lifetime 86400
}

seed_orders() {
  local commands

  [ "$WITH_SEED" = 1 ] || return 0
  commands="$(as_www php bin/magento list --raw)"
  if grep -q '^myparcel:seed:orders ' <<<"$commands"; then
    magento myparcel:seed:orders --count=200
  fi
}

upgrade_magento() {
  if ! as_www php bin/magento setup:db:status >/dev/null; then
    magento setup:upgrade --keep-generated
    UPGRADED=1
  fi
}

set_deploy_mode() {
  local current
  current="$(as_www php bin/magento deploy:mode:show)"

  if ! grep -q "mode: $MAGENTO_MODE\." <<<"$current"; then
    magento deploy:mode:set "$MAGENTO_MODE" --skip-compilation
  fi
}

deploy_static_content() {
  log "> bin/magento setup:static-content:deploy"
  # shellcheck disable=SC2046 # one argument per locale
  as_www php bin/magento setup:static-content:deploy -f --jobs=4 \
    --theme Magento/luma --theme Magento/backend \
    $(/usr/local/lib/magento-scripts/build/locales.sh)
  # Outside production mode, Magento writes deployed_version.txt also without a deploy, so the start checks this file.
  # Not a dotfile: the static cleanup of Magento (Flush Static Files Cache) must remove it.
  as_www touch pub/static/myparcel_deployed.txt
}

# A plugin install, a code copy, module changes, setup:upgrade without --keep-generated and developer mode remove the
# compiled files.
compile_when_missing() {
  [ "$MAGENTO_MODE" = production ] || return 0

  if [ ! -e generated/metadata/global.php ]; then
    magento setup:di:compile
  fi
  if [ ! -e pub/static/myparcel_deployed.txt ]; then
    deploy_static_content
  fi
}

set_base_urls() {
  local secure=0
  [[ "$FULL_URL" == https://* ]] && secure=1

  set_config web/unsecure/base_url "$FULL_URL/"
  set_config web/secure/base_url "$FULL_URL/"
  set_config web/secure/use_in_frontend "$secure"
  set_config web/secure/use_in_adminhtml "$secure"
}

# A shop that the internet can reach must not keep the default password, also when it was installed with it.
# admin:user:create changes the password of an existing user.
apply_admin_password() {
  is_local_url "$FULL_URL" && return 0

  magento admin:user:create \
    --admin-user="$ADMIN_USER" \
    --admin-password="$ADMIN_PASSWORD" \
    --admin-email="$ADMIN_EMAIL" \
    --admin-firstname=Admin \
    --admin-lastname=MyParcel
}
