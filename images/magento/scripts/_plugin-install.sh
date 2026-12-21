# Installs the plugin and the SDK from a release, a branch (Composer vcs repository) or a local checkout (Composer path
# repository), plus EXTRA_PACKAGES and the packages in plugins/extra. The marker in the volume holds the hash of the
# installed choice.
PLUGIN_INSTALL_MARKER=/var/www/html/.plugin-install-applied
PLUGIN_INSTALL_CHANGED=0
EXTRA_PATHS=()
COMPOSER_PACKAGES=()

plugin_install_hash() {
  printf '%s\n' "$PLUGIN_VERSION" "$SDK_VERSION" "$PLUGIN_PATH" "$SDK_PATH" "$EXTRA_PACKAGES" "${EXTRA_PATHS[@]}" \
    | sha256sum | cut -d' ' -f1
}

# composer.json and vendor/ hold the previous choice. The copy of the image has neither.
reset_to_image_code() {
  log "Resetting the Magento code to the code of the image"
  rm -f .build-stamp
  sync_code
}

# no-api: the GitHub API allows 60 requests per hour without a token, and these repositories have hundreds of tags.
add_vcs_package() {
  local name="$1" url="$2" package="$3" version="$4"

  as_www composer config "repositories.$name" "{\"type\":\"vcs\",\"url\":\"$url\",\"no-api\":true}"
  COMPOSER_PACKAGES+=("$package:$version")
}

# An optional 4th argument sets the package version, so that an exact requirement of the plugin matches.
add_path_package() {
  local name="$1" variable="$2" path="$3" version="${4:-}" package versions=""

  # Static content deploy reads module files relative to the Magento root, so a module outside it fails
  case "$(realpath -m "$path")" in
    /var/www/html/plugins/*) ;;
    *) fail "$variable=$path is outside /var/www/html/plugins: mount the checkout at /var/www/html/plugins/<name>" ;;
  esac
  [ -f "$path/composer.json" ] || fail "$variable=$path has no composer.json: mount the checkout at $path"
  package="$(jq -r .name "$path/composer.json")"
  [ -z "$version" ] || versions=",\"versions\":{\"$package\":\"$version\"}"
  as_www composer config "repositories.$name" "{\"type\":\"path\",\"url\":\"$path\",\"options\":{\"symlink\":true$versions}}"
  COMPOSER_PACKAGES+=("$package:@dev")
}

# The exact SDK version that the plugin checkout or the newest release requires, or nothing for a range or a branch.
required_sdk_version() {
  local version

  if [ -n "$PLUGIN_PATH" ]; then
    version="$(jq -r '.require["myparcelnl/sdk"] // empty' "$PLUGIN_PATH/composer.json" 2>/dev/null || true)"
  elif [ -z "$PLUGIN_VERSION" ]; then
    version="$(as_www composer show --available --format=json myparcelnl/magento 2>/dev/null \
      | jq -r '.requires["myparcelnl/sdk"] // empty' 2>/dev/null || true)"
  else
    return 0
  fi
  version="${version%@*}"
  if [[ "$version" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]]; then
    printf '%s' "$version"
  fi
}

# A branch gets an inline alias to the required version, unless the value already has one ("dev-x as 1.2.3").
sdk_constraint() {
  if [ -n "$1" ] && [[ "$SDK_VERSION" == dev-* ]] && [[ "$SDK_VERSION" != *" as "* ]]; then
    printf '%s as %s' "$SDK_VERSION" "$1"
  else
    printf '%s' "$SDK_VERSION"
  fi
}

# Runs jq with the given arguments on a file and writes the result back. Leaves the file as it is when jq fails.
jq_in_place() {
  local file="$1" tmp status=0
  shift

  tmp="$(mktemp)"
  # cat, not mv: keeps the owner www-data
  jq "$@" "$file" > "$tmp" && cat "$tmp" > "$file" || status=$?
  rm -f "$tmp"
  return "$status"
}

# Adds advisory IDs (a JSON array) to ignore-id as rules that do not block, so that `composer audit` still reports them.
allow_advisories() {
  jq_in_place "$2" --argjson ids "$1" '
    .config.policy.advisories["ignore-id"] |= (
      ((if type == "array" then map({(.): null}) | add else . end) // {})
      + ($ids | map({(.): {reason: "Ignored by the plugin install of the start", "on-block": true, "on-audit": false}}) | add // {})
    )'
}

# Puts back the Composer policy that allow_advisories changed (a JSON value, null when there was none).
restore_policy() {
  jq_in_place "$2" --argjson policy "$1" 'if $policy == null then del(.config.policy) else .config.policy = $policy end'
}

# Prints the advisory IDs in the output of a failed `composer require`, separated by spaces.
# Reads the quoted list of Composer's message: a repository other than Packagist can use any ID format.
blocked_advisories() {
  grep -oE 'security advisories \([^)]*\)' "$1" | grep -oE '"[^"]+"' | tr -d '"' | sort -u | paste -sd ' ' - || true
}

# Runs composer require for COMPOSER_PACKAGES. When security advisories block a package, logs them and runs it once
# more with them ignored: a new advisory must not stop a development shop. Writes the Composer output to $1.
require_packages() {
  local output="$1" blocked policy status=0
  # The exit code of composer, not of tee. `local -` puts back the shell options on return.
  local -
  set -o pipefail

  as_www composer require --no-progress --update-with-dependencies "${COMPOSER_PACKAGES[@]}" 2>&1 | tee "$output" && return 0
  blocked="$(blocked_advisories "$output")"
  [ -n "$blocked" ] || return 1

  log "WARNING: the security advisories $blocked block a package. The output above names the package. The start ignores these advisories for this install"
  # Only for this Composer run: a later `composer update` of the developer blocks these advisories again
  policy="$(jq -c '.config.policy // null' composer.json)"
  # shellcheck disable=SC2086 # one argument per ID
  allow_advisories "$(jq -cn '$ARGS.positional' --args $blocked)" composer.json
  log "> composer require ${COMPOSER_PACKAGES[*]}, with these advisories ignored"
  as_www composer require --no-progress --update-with-dependencies "${COMPOSER_PACKAGES[@]}" 2>&1 | tee "$output" || status=$?
  restore_policy "$policy" composer.json
  blocked="$(blocked_advisories "$output")"
  if [ "$status" != 0 ] && [ -n "$blocked" ]; then
    log "After the retry, the security advisories $blocked block a package. The output above names the package"
  fi
  return "$status"
}

# Uses a checkout at /var/www/html/plugins/<folder> when its *_PATH is empty. A set *_VERSION wins over the checkout.
# Detects on composer.json: the vendor/ tmpfs of the compose file makes empty folders when nothing is mounted.
detect_checkout() {
  local variable="$1" version_variable="$2" path="/var/www/html/plugins/$3"

  [ -z "${!variable}" ] || return 0
  if [ ! -f "$path/composer.json" ]; then
    # Only vendor/ (the tmpfs) means nothing is mounted. Other files mean a wrong source path.
    ls -A "$path" 2>/dev/null | grep -qvx vendor && log "WARNING: $path has no composer.json, so it is not used. Check the source path in docker-compose.override.yml"
    return 0
  fi
  if [ -n "$version_variable" ] && [ -n "${!version_variable}" ]; then
    log "The checkout in $path is not used, because $version_variable is set"
    return 0
  fi
  printf -v "$variable" '%s' "$path"
  log "Using the checkout in $path ($variable)"
}

# Each folder in /var/www/html/plugins/extra with a composer.json becomes a path package, for example a seed module.
detect_extra_packages() {
  local path

  for path in /var/www/html/plugins/extra/*/; do
    path="${path%/}"
    [ -f "$path/composer.json" ] || continue
    EXTRA_PATHS+=("$path")
    log "Using the extra package in $path"
  done
}

# The config.php of the image does not have the new modules.
enable_modules() {
  log "> bin/magento module:enable --all, module:disable of build/disabled-modules.sh"
  as_www /usr/local/lib/magento-scripts/build/enable-modules.sh
}

install_plugin() {
  local wanted applied="" sdk_required="" hint="" output path extra

  detect_checkout PLUGIN_PATH PLUGIN_VERSION magento
  detect_checkout SDK_PATH SDK_VERSION sdk
  detect_extra_packages

  [ -z "$PLUGIN_VERSION" ] || [ -z "$PLUGIN_PATH" ] || fail "Set PLUGIN_VERSION or PLUGIN_PATH, not both"
  [ -z "$SDK_VERSION" ] || [ -z "$SDK_PATH" ] || fail "Set SDK_VERSION or SDK_PATH, not both"

  wanted="$(plugin_install_hash)"
  [ -e "$PLUGIN_INSTALL_MARKER" ] && applied="$(cat "$PLUGIN_INSTALL_MARKER")"
  [ "$wanted" = "$applied" ] && return 0

  [ -z "$applied" ] || reset_to_image_code

  # Not a hash: after a failed Composer run, the next start resets the code first
  echo pending > "$PLUGIN_INSTALL_MARKER"

  if [ -n "$SDK_VERSION$SDK_PATH" ]; then
    sdk_required="$(required_sdk_version)"
    hint=". The plugin requires myparcelnl/sdk ${sdk_required:-<see its composer.json>}; use SDK_VERSION=\"dev-<branch> as <that version>\""
  fi

  if [ -n "$PLUGIN_VERSION" ]; then
    add_vcs_package myparcel-magento https://github.com/myparcelnl/magento myparcelnl/magento "$PLUGIN_VERSION"
  elif [ -n "$PLUGIN_PATH" ]; then
    add_path_package myparcel-magento PLUGIN_PATH "$PLUGIN_PATH"
  else
    # The newest release on Packagist
    COMPOSER_PACKAGES+=(myparcelnl/magento)
  fi
  [ -z "$SDK_VERSION" ] || add_vcs_package myparcel-sdk https://github.com/myparcelnl/sdk myparcelnl/sdk "$(sdk_constraint "$sdk_required")"
  [ -z "$SDK_PATH" ] || add_path_package myparcel-sdk SDK_PATH "$SDK_PATH" "$sdk_required"
  for path in "${EXTRA_PATHS[@]}"; do
    add_path_package "extra-$(basename "$path")" plugins/extra "$path"
  done
  read -ra extra <<<"$EXTRA_PACKAGES"
  COMPOSER_PACKAGES+=("${extra[@]}")

  log "> composer require ${COMPOSER_PACKAGES[*]}"
  output="$(mktemp)"
  require_packages "$output" || fail "Composer could not install ${COMPOSER_PACKAGES[*]}$hint"
  rm -f "$output"

  enable_modules
  rm -rf var/cache var/page_cache var/view_preprocessed
  printf '%s\n' "$wanted" > "$PLUGIN_INSTALL_MARKER"
  PLUGIN_INSTALL_CHANGED=1
}

# setup:di:compile loads every PHP file in a module folder, also the checkout's own vendor/ (from composer install for PhpStorm).
check_checkout_vendors() {
  local path

  [ "$MAGENTO_MODE" = production ] && [ ! -e generated/metadata/global.php ] || return 0
  for path in "$PLUGIN_PATH" "${EXTRA_PATHS[@]}"; do
    if [ -n "$path" ] && [ -n "$(ls -A "$path/vendor" 2>/dev/null)" ]; then
      fail "$path/vendor is not empty, and setup:di:compile loads it. Mount an empty folder over it in the php container (compose: tmpfs: [$path/vendor])"
    fi
  done
}
