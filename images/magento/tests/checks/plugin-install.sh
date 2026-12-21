# shellcheck shell=bash
# Checks of the plugin install: release, branch, local checkout, a bad branch, and the SDK from a branch or a checkout.
# Sourced by smoke.sh.

plugin_link_is() {
  [ "$(in_php 'readlink -f vendor/myparcelnl/magento')" = "$1" ] && in_php 'test ! -e app/code/MyParcelNL'
}

# Sets CHECKOUT to a plugin checkout of a commit (2nd argument) with its own vendor/, as a developer has it for PhpStorm.
prepare_checkout() {
  CHECKOUT="${PLUGIN_CHECKOUT:-$SMOKE_TMP/magento}"

  if [ ! -d "$CHECKOUT" ]; then
    { git init -q "$CHECKOUT" && git -C "$CHECKOUT" fetch -q --depth 1 https://github.com/myparcelnl/magento "$2" \
      && git -C "$CHECKOUT" checkout -q FETCH_HEAD; } || return 1
  fi
  # Not only the folder: Docker makes an empty vendor/ on the host for the tmpfs mount point
  if [ ! -e "$CHECKOUT/vendor/autoload.php" ]; then
    docker run --rm --user "$(id -u):$(id -g)" -e COMPOSER_HOME=/tmp/composer -v "$CHECKOUT:/checkout" -w /checkout \
      --entrypoint composer "$1" install --no-progress --quiet || return 1
  fi
}

# Writes a compose file that mounts a checkout (default CHECKOUT) at /var/www/html/plugins/<name> in php and web.
# compose.yml has a vendor/ tmpfs only for the default names (magento, sdk).
checkout_compose_file() {
  local file="$SMOKE_TMP/checkout-$1.yml" path="${2:-$CHECKOUT}"

  printf 'services:\n  php:\n    volumes:\n      - %s:/var/www/html/plugins/%s\n  web:\n    volumes:\n      - %s:/var/www/html/plugins/%s:ro\n' \
    "$path" "$1" "$path" "$1" > "$file"
  printf '%s' "$file"
}

# Without a checkout, the vendor/ tmpfs leaves empty folders in plugins/. They must not look like a checkout.
release_without_checkout() {
  in_php 'test -d plugins/magento/vendor && test ! -e plugins/magento/composer.json' \
    && package_version_is myparcelnl/magento "$1" && ! log_has_since "$SINCE_FIRST_START" 'Using the checkout'
}

# Files of the checkout on the host. vendor/ is a tmpfs in php, so the copy of the image code cannot reach it.
checkout_file_count() {
  find "$CHECKOUT" -path "$CHECKOUT/vendor" -prune -o -type f -print | wc -l | tr -d ' '
}

# Succeeds when the installed package $1 is at the commit $2.
package_commit_is() {
  [ -n "$2" ] && [ "$(in_php "composer show --format=json $1 | jq -r '.source.reference'")" = "$2" ]
}

# Arguments: the URL, and the SDK version, commit and requirement of the plugin release.
# Both checks use the commit of that release: a moving SDK branch can drop classes that the plugin release uses.
sdk_install_checks() {
  local url="$1" version="$2" commit="$3" required="$4" sdk checkout="$SMOKE_TMP/sdk" since start

  # dev-main#<commit> installs that commit, also when no branch has it. The start adds the alias only for an
  # exact requirement; for a range, the developer gives it, as the hint of the start says.
  sdk="dev-main#$commit"
  [ "${required%@*}" = "$version" ] || sdk="$sdk as $version"
  STACK_FILES=()
  COMPOSE_ENV=("${BASE_ENV[@]}" SDK_VERSION="$sdk")
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  start=$SECONDS
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  # The release has the same commit: only the version shows the branch
  if wait_ready "$since" 60 && package_version_is myparcelnl/sdk dev-main && package_commit_is myparcelnl/sdk "$commit" \
    && http_ok "$url/"; then
    pass "SDK from a branch, pinned to the commit of $version"
  else
    fail "SDK from a branch, pinned to the commit of $version"
  fi
  echo "  SDK branch start took $((SECONDS - start)) s"

  if [ ! -d "$checkout" ]; then
    { git init -q "$checkout" && git -C "$checkout" fetch -q --depth 1 https://github.com/myparcelnl/sdk "$commit" \
      && git -C "$checkout" checkout -q FETCH_HEAD; } || echo "  Could not get SDK commit $commit" >&2
  fi
  STACK_FILES=(-f "$(checkout_compose_file sdk "$checkout")")
  COMPOSE_ENV=("${BASE_ENV[@]}")
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  start=$SECONDS
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  if wait_ready "$since" 60 && log_has_since "$since" 'Using the checkout in /var/www/html/plugins/sdk (SDK_PATH)' \
    && [ "$(in_php 'readlink -f vendor/myparcelnl/sdk')" = /var/www/html/plugins/sdk ] \
    && package_version_is myparcelnl/sdk "$version" && http_ok "$url/"; then
    pass "local SDK checkout is found without SDK_PATH and gets the SDK version that the plugin requires"
  else
    fail "local SDK checkout is found without SDK_PATH and gets the SDK version that the plugin requires"
  fi
  echo "  SDK checkout start took $((SECONDS - start)) s"
}

plugin_install_checks() {
  local url="http://localhost:$1" image release commit since start state id files sdk

  image="$(stack ps --format '{{.Image}}' php)"
  # The release that the first start installed
  release="$(in_php "composer show --format=json myparcelnl/magento | jq -r '.versions[0]'")"
  # The branch and the checkout use the commit of that release: a change on plugin main must not stop the image tags
  commit="$(in_php "composer show --format=json myparcelnl/magento | jq -r '.source.reference // empty'")"
  expect "empty plugins/<name>/vendor folders do not count as a checkout" release_without_checkout "$release"
  # Read while the stack runs the release: the SDK checks need the SDK of the release
  sdk="$(in_php "composer show --format=json myparcelnl/sdk | jq -r '.versions[0] + \" \" + .source.reference'
    jq -r '.require[\"myparcelnl/sdk\"] // empty' vendor/myparcelnl/magento/composer.json")"

  prepare_checkout "$image" "$commit" || echo "  Could not prepare the plugin checkout" >&2
  stack down -v --remove-orphans >/dev/null 2>&1

  # A first install with a failing FIRST_INSTALL_COMMAND, on new volumes. stack run gives the container id for wait_exit
  STACK_FILES=()
  COMPOSE_ENV=("${BASE_ENV[@]}")
  stack up -d --wait db opensearch >/dev/null 2>&1 || true
  start=$SECONDS
  id="$(stack run -d --no-deps -e 'FIRST_INSTALL_COMMAND=exit 3' php)"
  state="$(wait_exit "$id" 900)"
  if [ "${state% *}" = exited ] && [ "$state" != "exited 0" ] \
    && grep -q 'FIRST_INSTALL_COMMAND failed: exit 3' <<<"$(docker logs "$id" 2>&1)" \
    && ! grep -q 'Magento is ready at ' <<<"$(docker logs "$id" 2>&1)"; then
    pass "a failing FIRST_INSTALL_COMMAND stops the first start"
  else
    fail "a failing FIRST_INSTALL_COMMAND stops the first start ($state)"
  fi
  echo "  First start with a failing FIRST_INSTALL_COMMAND took $((SECONDS - start)) s"
  docker rm -f "$id" >/dev/null
  stack down -v --remove-orphans >/dev/null 2>&1
  STACK_FILES=(-f "$(checkout_compose_file magento)")
  # Also a first install without extras: an empty plugins/extra/smoke and empty settings
  mkdir -p "$SMOKE_TMP/no-extra"
  COMPOSE_ENV=("${BASE_ENV[@]}" PLUGIN_VERSION="dev-main#$commit" EXTRA_PACKAGES= FIRST_INSTALL_COMMAND= EXTRA_PACKAGE_SOURCE="$SMOKE_TMP/no-extra")
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  start=$SECONDS
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  if wait_ready "$since" 60 && package_version_is myparcelnl/magento dev-main \
    && package_commit_is myparcelnl/magento "$commit" && http_ok "$url/"; then
    pass "plugin from a branch, pinned to the commit of $release"
  else
    fail "plugin from a branch, pinned to the commit of $release"
  fi
  expect "the first start of a branch deploys the static content" styles_ok "$url/"
  expect "a first install without extras installs no extra package and runs no command" in_php \
    '! jq -e ".require[\"psr/link\"]" composer.json && test ! -e vendor/myparcelnl/smoke-extra-package && test ! -e var/first-install-command-ran'
  expect "PLUGIN_VERSION wins over a mounted checkout" \
    log_has_since "$since" 'The checkout in /var/www/html/plugins/magento is not used, because PLUGIN_VERSION is set'
  echo "  Branch first start took $((SECONDS - start)) s (release: $FIRST_START_TIME s)"

  STACK_FILES=()
  COMPOSE_ENV=("${BASE_ENV[@]}")
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  start=$SECONDS
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  if wait_ready "$since" 60 && log_has_since "$since" 'Resetting the Magento code' \
    && package_version_is myparcelnl/magento "$release" && http_ok "$url/"; then
    pass "back to the release ($release)"
  else
    fail "back to the release ($release)"
  fi
  echo "  Back to the release took $((SECONDS - start)) s"

  # Only the extras change: the plugin install must run again
  COMPOSE_ENV=("${BASE_ENV[@]}" EXTRA_PACKAGES=)
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  start=$SECONDS
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  if wait_ready "$since" 60 && log_has_since "$since" 'Resetting the Magento code' \
    && in_php '! jq -e ".require[\"psr/link\"]" composer.json >/dev/null' && http_ok "$url/"; then
    pass "a change of EXTRA_PACKAGES alone installs again"
  else
    fail "a change of EXTRA_PACKAGES alone installs again"
  fi
  echo "  Start after an EXTRA_PACKAGES change took $((SECONDS - start)) s"

  STACK_FILES=(-f "$(checkout_compose_file custom)")
  COMPOSE_ENV=("${BASE_ENV[@]}" PLUGIN_PATH=/var/www/html/plugins/custom)
  stack stop php >/dev/null 2>&1
  start=$SECONDS
  id="$(stack run -d --no-deps php)"
  state="$(wait_exit "$id" 600)"
  if [ "${state% *}" = exited ] && [ "$state" != "exited 0" ] \
    && grep -q '/var/www/html/plugins/custom/vendor is not empty' <<<"$(docker logs "$id" 2>&1)"; then
    pass "custom checkout path without a vendor/ tmpfs stops the start"
  else
    fail "custom checkout path without a vendor/ tmpfs stops the start ($state)"
  fi
  echo "  Local checkout up to the vendor/ check took $((SECONDS - start)) s"
  docker rm -f "$id" >/dev/null

  STACK_FILES=(-f "$(checkout_compose_file magento)")
  COMPOSE_ENV=("${BASE_ENV[@]}")
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  start=$SECONDS
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  if wait_ready "$since" 60 && log_has_since "$since" 'Using the checkout in /var/www/html/plugins/magento (PLUGIN_PATH)' \
    && plugin_link_is /var/www/html/plugins/magento && http_ok "$url/"; then
    pass "local checkout is found without PLUGIN_PATH"
  else
    fail "local checkout is found without PLUGIN_PATH"
  fi
  if [ -d "$CHECKOUT/vendor/magento/framework" ] && in_php 'test -e generated/metadata/global.php' \
    && in_php 'bin/magento deploy:mode:show | grep -q production' && styles_ok "$url/"; then
    pass "local checkout with its own vendor/ compiles in production mode"
  else
    fail "local checkout with its own vendor/ compiles in production mode"
  fi
  echo "  Local checkout compile and start took $((SECONDS - start)) s"

  files="$(checkout_file_count)"
  stack exec -T php bash -c 'echo smoke-old-image > .build-stamp'
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  stack restart php >/dev/null
  if wait_ready "$since" && log_has_since "$since" 'Copying the Magento code of build' \
    && [ "$files" -gt 0 ] && [ "$(checkout_file_count)" = "$files" ]; then
    pass "image update keeps the files of the local checkout ($files)"
  else
    fail "image update keeps the files of the local checkout ($files before, $(checkout_file_count) after)"
  fi

  # shellcheck disable=SC2086 # version, commit and requirement, separated by white space
  sdk_install_checks "$url" $sdk

  STACK_FILES=()
  COMPOSE_ENV=("${BASE_ENV[@]}")
  stack stop php >/dev/null 2>&1
  start=$SECONDS
  id="$(stack run -d --no-deps -e PLUGIN_VERSION=dev-does-not-exist php)"
  state="$(wait_exit "$id" 300)"
  if [ "${state% *}" = exited ] && [ "$state" != "exited 0" ] \
    && grep -q 'Composer could not install myparcelnl/magento:dev-does-not-exist' <<<"$(docker logs "$id" 2>&1)"; then
    pass "bad branch fails"
  else
    fail "bad branch fails ($state)"
  fi
  echo "  Bad branch took $((SECONDS - start)) s"
  docker logs --tail 3 "$id"
  docker rm -f "$id" >/dev/null

  COMPOSE_ENV=("${BASE_ENV[@]}")
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  if wait_ready "$since" 60 && package_version_is myparcelnl/magento "$release" && http_ok "$url/"; then
    pass "release after a bad branch"
  else
    fail "release after a bad branch"
  fi
}
