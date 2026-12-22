# Installs the Magento code of MAGENTO_VERSION into the web-data volume. Run in /var/www/html.

VERSIONS_FILE=/usr/local/lib/magento-scripts/versions.json
# Written last, so that an interrupted install runs again on the next start
VERSION_MARKER=.magento-version
# Copies of Magento without the plugin, for reset_to_installed_code
CLEAN_COMPOSER_JSON=.magento-composer.json
CLEAN_COMPOSER_LOCK=.magento-composer.lock
CLEAN_CONFIG_PHP=.magento-config.php
INSTALL_DIR=/var/www/html/.install-tmp
MIRROR=https://mirror.mage-os.org/
CODE_SYNCED=0

# Stops the start when versions.json has no entry for MAGENTO_VERSION with the PHP version of the image.
# Sets MAGENTO_VERSION to the version in versions.json: a minor version, such as 2.4.8, gets the patch of that minor.
check_version_pair() {
  local versions resolved

  versions="$(jq -r --arg php "$PHP_VERSION" '[.[] | select(.php | index($php)) | .magento] | join(", ")' "$VERSIONS_FILE")"
  [ -n "$MAGENTO_VERSION" ] || fail "Set MAGENTO_VERSION. Versions for PHP $PHP_VERSION: $versions"
  resolved="$(jq -r --arg m "$MAGENTO_VERSION" --arg php "$PHP_VERSION" 'first(.[]
    | select((.php | index($php)) and (.magento == $m or (.magento | split("-")[0]) == $m)) | .magento) // empty' \
    "$VERSIONS_FILE")"
  if [ -n "$resolved" ]; then
    MAGENTO_VERSION="$resolved"
  elif [ "$(cat "$VERSION_MARKER" 2>/dev/null)" = "$MAGENTO_VERSION" ]; then
    # A newer image can drop the version of an existing shop
    log "WARNING: Magento $MAGENTO_VERSION is not in versions.json for PHP $PHP_VERSION. The start keeps the installed code. Versions for PHP $PHP_VERSION: $versions"
  else
    fail "Magento $MAGENTO_VERSION is not in versions.json for PHP $PHP_VERSION. Versions for PHP $PHP_VERSION: $versions"
  fi
}

# Installs the code when the volume has no code of MAGENTO_VERSION. Keeps env.php, pub/media, var/ and plugins/.
# plugins/ holds the bind-mounted checkouts: without the exclude, --delete removes the developer's files.
install_code() {
  [ "$(cat "$VERSION_MARKER" 2>/dev/null)" = "$MAGENTO_VERSION" ] && return 0

  log "Installing the code of Magento $MAGENTO_VERSION"
  rm -rf "$INSTALL_DIR"
  install -d -o www-data -g www-data "$INSTALL_DIR"
  (cd "$INSTALL_DIR" && download_magento) \
    || fail "The install of Magento $MAGENTO_VERSION failed. The output above gives the cause. Composer installs it from $MIRROR: check that the container reaches it."

  rsync -a --delete \
    --exclude=/.install-tmp/ \
    --exclude="/$VERSION_MARKER" \
    --exclude=/.plugin-install-applied \
    --exclude=/app/etc/env.php \
    --exclude=/pub/media/ \
    --exclude=/var/ \
    --exclude=/plugins/ \
    "$INSTALL_DIR/" ./
  rsync -a --ignore-existing "$INSTALL_DIR/pub/media/" pub/media/
  install -d -o www-data -g www-data var
  rm -rf "$INSTALL_DIR" .plugin-install-applied
  printf '%s\n' "$MAGENTO_VERSION" > "$VERSION_MARKER"
  CODE_SYNCED=1
}

# Runs Composer and module:enable in the current folder, as www-data. The accepted advisories of versions.json go to a
# global config for create-project, then to the project's composer.json.
download_magento() {
  local advisories home packs

  advisories="$(jq -c --arg m "$MAGENTO_VERSION" 'first(.[] | select(.magento == $m)) | .accepted_advisories // []' "$VERSIONS_FILE")"
  home="$(mktemp -d)"
  jq -n --argjson ids "$advisories" '{config: {policy: {advisories: {"ignore-id": $ids}}}}' > "$home/config.json"
  chown -R www-data:www-data "$home"

  log "> composer create-project magento/project-community-edition:$MAGENTO_VERSION"
  composer_for_install --empty-first env COMPOSER_HOME="$home" composer create-project --no-progress --repository-url="$MIRROR" \
    "magento/project-community-edition:$MAGENTO_VERSION" . || return 1
  rm -rf "$home"

  # Drop repo.magento.com: it needs keys
  as_www bash -c 'jq --argjson ids "$1" '\''del(.repositories)
    | if ($ids | length) > 0 then .config.policy.advisories["ignore-id"] = $ids else . end'\'' composer.json > composer.json.new' \
    _ "$advisories" && as_www mv composer.json.new composer.json || return 1
  as_www composer config repositories.mage-os composer "$MIRROR" || return 1
  # The plugin releases need the SDK beta; prefer-stable keeps every other package stable
  as_www composer config minimum-stability beta && as_www composer config prefer-stable true || return 1

  # Community language packs (Magento Community Engineering, Crowdin) for the locales of locales.sh; en_US is in core
  packs="$(/usr/local/lib/magento-scripts/build/locales.sh | grep -vx en_US | tr 'A-Z' 'a-z' | sed 's#^#community-engineering/language-#')"
  log "> composer require of the language packs"
  # shellcheck disable=SC2086 # one argument per package
  composer_for_install composer require --no-progress $packs || return 1

  # Writes app/etc/config.php with the disabled modules of disabled-modules.sh. setup:install makes env.php.
  log "> bin/magento module:enable --all, module:disable of build/disabled-modules.sh"
  as_www /usr/local/lib/magento-scripts/build/enable-modules.sh >/dev/null && rm -f app/etc/env.php || return 1
  as_www cp composer.json "$CLEAN_COMPOSER_JSON" && as_www cp composer.lock "$CLEAN_COMPOSER_LOCK" \
    && as_www cp app/etc/config.php "$CLEAN_CONFIG_PHP"
}

# composer.json, vendor/ and config.php hold the previous plugin choice. composer install removes each package that the
# clean composer.lock does not have.
# Runs a Composer command of the install of Magento as www-data. When security advisories that versions.json does not
# accept block it, logs a warning and runs it once more without blocking, so that a new advisory does not stop a shop.
# --empty-first empties the current folder before that run, for create-project.
composer_for_install() {
  local output blocked status=0 empty=0
  # The exit code of composer, not of tee. `local -` puts back the shell options on return.
  local -
  set -o pipefail

  [ "$1" != --empty-first ] || { empty=1; shift; }
  output="$(mktemp)"
  as_www "$@" 2>&1 | tee "$output" || status=$?
  blocked="$(blocked_advisories "$output")"
  rm -f "$output"
  [ "$status" != 0 ] || return 0
  [ -n "$blocked" ] || return "$status"

  # The smoke test fails on this line: CI must not push an image with an advisory that nobody checked
  log "WARNING: security advisories that versions.json does not accept block a package of Magento $MAGENTO_VERSION: $blocked. The output above names the package. The start installs it without blocking"
  [ "$empty" = 0 ] || find . -mindepth 1 -delete
  as_www "$@" --no-blocking
}

reset_to_installed_code() {
  log "Resetting the Magento code to Magento $MAGENTO_VERSION without the plugin"
  as_www cp "$CLEAN_COMPOSER_JSON" composer.json
  as_www cp "$CLEAN_COMPOSER_LOCK" composer.lock
  as_www cp "$CLEAN_CONFIG_PHP" app/etc/config.php
  as_www composer install --no-progress
  # compile_when_missing must compile again: the old files hold the code and the static files of the previous plugin
  rm -rf generated/code generated/metadata var/view_preprocessed
  find pub/static -mindepth 1 -maxdepth 1 ! -name .htaccess -exec rm -rf {} +
}
