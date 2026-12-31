# Installs the Magento code and the database. Run in /var/www/html.

VERSIONS_FILE=/usr/local/lib/magento-scripts/versions.json
# Written last, so that an interrupted code install runs again on the next start
VERSION_MARKER=.magento-version
INSTALL_MARKER=dev/myparcel_image/install_complete
MIRROR=https://mirror.mage-os.org/
# admin:user:create stops when the email of the existing user is different
ADMIN_EMAIL=admin@example.com

# Resolves MAGENTO_VERSION to the installed version when it matches, else to the version in versions.json for the PHP
# version of the image, and stops the start when there is neither. A matching installed version skips the PHP check.
check_version_pair() {
  local versions resolved installed

  installed="$(cat "$VERSION_MARKER" 2>/dev/null || true)"
  versions="$(jq -r --arg php "$PHP_VERSION" '[.[] | select(.php | index($php)) | .magento] | join(", ")' "$VERSIONS_FILE")"
  resolved="$(jq -r --arg version "$MAGENTO_VERSION" --arg php "$PHP_VERSION" 'first(.[]
    | select((.php | index($php)) and (.magento == $version or (.magento | split("-")[0]) == $version)) | .magento) // empty' \
    "$VERSIONS_FILE")"
  # A newer image with another patch, or without this version, keeps the installed shop
  if [ -n "$installed" ] && { [ "$installed" = "$MAGENTO_VERSION" ] || [ "${installed%%-*}" = "$MAGENTO_VERSION" ]; }; then
    [ "$installed" = "$resolved" ] \
      || log "Keeping the installed Magento $installed. To install ${resolved:-another version}, remove the shop data: docker compose down -v"
    MAGENTO_VERSION="$installed"
    return 0
  fi
  [ -n "$resolved" ] || fail "Set MAGENTO_VERSION to a version for PHP $PHP_VERSION: $versions"
  MAGENTO_VERSION="$resolved"
}

install_code() {
  local installed

  installed="$(cat "$VERSION_MARKER" 2>/dev/null || true)"
  [ "$installed" = "$MAGENTO_VERSION" ] && return 0
  [ -z "$installed" ] \
    || fail "Magento $installed is installed, and MAGENTO_VERSION is $MAGENTO_VERSION. To install $MAGENTO_VERSION, remove the shop data: docker compose down -v"

  # create-project refuses a folder that is not empty, and plugins/ holds the mounted checkouts
  log "> composer create-project magento/project-community-edition:$MAGENTO_VERSION"
  rm -rf /tmp/magento
  as_www composer create-project --no-install --no-progress --repository-url="$MIRROR" \
    "magento/project-community-edition:$MAGENTO_VERSION" /tmp/magento || fail "Composer could not get Magento $MAGENTO_VERSION from $MIRROR"
  # Only the mirror: repo.magento.com needs keys. No advisory blocks a package, so old plugin releases install.
  jq --arg mirror "$MIRROR" '.repositories = {"mage-os": {type: "composer", url: $mirror}}
    | .require += {"community-engineering/language-fr_fr": "*", "community-engineering/language-it_it": "*",
      "community-engineering/language-nl_nl": "*"}
    | .config.policy.advisories.block = false' /tmp/magento/composer.json | as_www tee composer.json >/dev/null
  log "> composer update"
  as_www composer update --no-progress --audit-format=plain || fail "Composer could not install Magento $MAGENTO_VERSION. The output above gives the cause"
  printf '%s\n' "$MAGENTO_VERSION" > "$VERSION_MARKER"
}

# Enables every module except two-factor authentication and the PayPal Braintree modules: the Braintree admin script
# needs Prototype.js and stops the JavaScript on every configuration page.
enable_modules() {
  local braintree

  log "> bin/magento module:enable --all, module:disable of two-factor authentication and PayPal Braintree"
  as_www php bin/magento module:enable --all >/dev/null || return 1
  braintree="$(as_www php bin/magento module:status | grep -E '^PayPal_Braintree[A-Za-z]*$' | sort -u || true)"
  # shellcheck disable=SC2086 # one argument per module
  as_www php bin/magento module:disable Magento_TwoFactorAuth Magento_AdminAdobeImsTwoFactorAuth $braintree >/dev/null
}

# Returns 0 when the database has Magento tables. Stops the start when the query fails.
database_is_installed() {
  local tables
  tables="$(db_query "SHOW TABLES LIKE 'core_config_data'")" || fail "Cannot read the database $DB_NAME on $DB_HOST"
  [ -n "$tables" ]
}

install_magento() {
  magento setup:install \
    --db-host="$DB_HOST:$DB_PORT" --db-name="$DB_NAME" --db-user="$DB_USER" --db-password="$DB_PASSWORD" \
    --search-engine=opensearch --opensearch-host="$OPENSEARCH_HOST" --opensearch-port="$OPENSEARCH_PORT" \
    --base-url="$FULL_URL/" --use-rewrites=1 --backend-frontname=admin \
    --admin-user="$ADMIN_USER" --admin-password="$ADMIN_PASSWORD" --admin-email="$ADMIN_EMAIL" \
    --admin-firstname=Admin --admin-lastname=MyParcel \
    --language=en_US --currency=EUR --timezone=Europe/Amsterdam
  # A developer stays logged in for a day, without captcha and without forced password changes
  set_config admin/captcha/enable 0
  set_config customer/captcha/enable 0
  set_config admin/security/password_is_forced 0
  set_config admin/security/password_lifetime 0
  set_config admin/security/session_lifetime 86400
  magento deploy:mode:set developer
  if [ -n "$FIRST_INSTALL_COMMAND" ]; then
    log "> $FIRST_INSTALL_COMMAND"
    as_www bash -c "$FIRST_INSTALL_COMMAND" || fail "FIRST_INSTALL_COMMAND failed: $FIRST_INSTALL_COMMAND"
  fi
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
  magento admin:user:create --admin-user="$ADMIN_USER" --admin-password="$ADMIN_PASSWORD" --admin-email="$ADMIN_EMAIL" \
    --admin-firstname=Admin --admin-lastname=MyParcel
}
