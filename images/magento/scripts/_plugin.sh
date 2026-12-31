# Installs the plugin from a release or a checkout in plugins/magento, and the SDK from a checkout in plugins/sdk or
# as the newest version, beta included, that fits the plugin. Composer path repositories link a checkout into vendor/.

PLUGIN_MARKER=.plugin-install-applied

install_plugin() {
  local plugin_path="" sdk_path="" wanted packages

  [ -f plugins/magento/composer.json ] && plugin_path=/var/www/html/plugins/magento
  [ -f plugins/sdk/composer.json ] && sdk_path=/var/www/html/plugins/sdk
  [ -z "$PLUGIN_VERSION" ] || [ -z "$plugin_path" ] || fail "Set PLUGIN_VERSION or mount a plugin checkout, not both"
  wanted="$PLUGIN_VERSION|$plugin_path|$sdk_path"
  [ "$(cat "$PLUGIN_MARKER" 2>/dev/null)" = "$wanted" ] && return 0

  # Not the choice: after a failed Composer run, the next start installs again
  echo pending > "$PLUGIN_MARKER"
  as_www composer config --unset repositories.myparcel-magento
  as_www composer config --unset repositories.myparcel-sdk
  if [ -n "$plugin_path" ]; then
    log "Using the plugin checkout in $plugin_path"
    as_www composer config repositories.myparcel-magento "{\"type\":\"path\",\"url\":\"$plugin_path\",\"options\":{\"symlink\":true}}"
    packages=(myparcelnl/magento:@dev)
  else
    packages=("myparcelnl/magento:${PLUGIN_VERSION:-*}")
  fi
  if [ -n "$sdk_path" ]; then
    log "Using the SDK checkout in $sdk_path"
    as_www composer config repositories.myparcel-sdk "{\"type\":\"path\",\"url\":\"$sdk_path\",\"options\":{\"symlink\":true}}"
    # Composer uses the version in the composer.json of the checkout
    packages+=(myparcelnl/sdk:@dev)
  else
    # The plugin requires an SDK beta, and Composer reads stability flags only in the root composer.json
    packages+=(myparcelnl/sdk:@beta)
  fi

  log "> composer require ${packages[*]}"
  as_www composer require --no-progress --audit-format=plain --update-with-dependencies "${packages[@]}" \
    || fail "Composer could not install ${packages[*]}. The output above gives the cause"
  enable_modules || fail "Magento could not enable the modules of the plugin"
  # The generated code, the caches and the static files hold the previous plugin; a static file of a removed
  # checkout is a link to nothing, and Magento does not publish the release over it
  rm -rf generated/code generated/metadata var/cache var/page_cache var/view_preprocessed
  find pub/static -mindepth 1 -maxdepth 1 ! -name .htaccess -exec rm -rf {} +
  printf '%s\n' "$wanted" > "$PLUGIN_MARKER"
}
