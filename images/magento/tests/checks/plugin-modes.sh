# shellcheck shell=bash
# Checks of the plugin modes: branch, release, local checkout and a bad branch. Sourced by smoke.sh.

plugin_link_is() {
  [ "$(in_php 'readlink -f vendor/myparcelnl/magento')" = "$1" ] && in_php 'test ! -e app/code/MyParcelNL'
}

# Sets CHECKOUT to a plugin checkout with its own vendor/, as a developer has it for PhpStorm.
prepare_checkout() {
  CHECKOUT="${PLUGIN_CHECKOUT:-$SMOKE_TMP/magento}"

  if [ ! -d "$CHECKOUT" ]; then
    git clone -q --depth 1 https://github.com/myparcelnl/magento "$CHECKOUT" || return 1
  fi
  if [ ! -d "$CHECKOUT/vendor" ]; then
    docker run --rm --user "$(id -u):$(id -g)" -e COMPOSER_HOME=/tmp/composer -v "$CHECKOUT:/checkout" -w /checkout \
      --entrypoint composer "$1" install --no-progress --quiet || return 1
  fi
}

# Writes a compose file that mounts CHECKOUT at /var/www/html/plugins/<name> in php and web.
# compose.yml has a vendor/ tmpfs only for the default names (magento, sdk, hyva-checkout).
checkout_compose_file() {
  local file="$SMOKE_TMP/checkout-$1.yml"

  printf 'services:\n  php:\n    volumes:\n      - %s:/var/www/html/plugins/%s\n  web:\n    volumes:\n      - %s:/var/www/html/plugins/%s:ro\n' \
    "$CHECKOUT" "$1" "$CHECKOUT" "$1" > "$file"
  printf '%s' "$file"
}

# Without a checkout, the vendor/ tmpfs leaves empty folders in plugins/. They must not look like a checkout.
release_without_checkout() {
  in_php 'test -d plugins/magento/vendor && test ! -e plugins/magento/composer.json && test ! -e .plugin-modes-applied' \
    && package_version_is myparcelnl/magento "$1" && ! log_has_since "$SINCE_FIRST_START" 'Using the checkout'
}

# Files of the checkout on the host. vendor/ is a tmpfs in php, so the sync cannot reach it.
checkout_file_count() {
  find "$CHECKOUT" -path "$CHECKOUT/vendor" -prune -o -type f -print | wc -l | tr -d ' '
}

plugin_mode_checks() {
  local image="$1" url="http://localhost:$2" release since start state id files

  release="$(docker image inspect --format '{{ index .Config.Labels "nl.myparcel.plugin.version" }}' "$image")"
  release="${release%%+*}"

  expect "empty plugins/<name>/vendor folders keep the release" release_without_checkout "$release"

  prepare_checkout "$image" || echo "  Could not prepare the plugin checkout" >&2
  stack down -v --remove-orphans >/dev/null 2>&1
  STACK_FILES=(-f "$(checkout_compose_file magento)")
  COMPOSE_ENV=("${BASE_ENV[@]}" PLUGIN_VERSION=dev-main)
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  start=$SECONDS
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  if wait_ready "$since" 60 && package_version_is myparcelnl/magento dev-main && http_ok "$url/nl/"; then
    pass "branch mode"
  else
    fail "branch mode"
  fi
  expect "PLUGIN_VERSION wins over a mounted checkout" \
    log_has_since "$since" 'The checkout in /var/www/html/plugins/magento is not used, because PLUGIN_VERSION is set'
  echo "  Branch mode first start took $((SECONDS - start)) s (release: $FIRST_START_TIME s)"

  STACK_FILES=()
  COMPOSE_ENV=("${BASE_ENV[@]}")
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  start=$SECONDS
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  if wait_ready "$since" 60 && package_version_is myparcelnl/magento "$release" && http_ok "$url/nl/"; then
    pass "back to release ($release)"
  else
    fail "back to release ($release)"
  fi
  echo "  Back to release took $((SECONDS - start)) s"

  STACK_FILES=(-f "$(checkout_compose_file custom)")
  COMPOSE_ENV=("${BASE_ENV[@]}" PLUGIN_PATH=/var/www/html/plugins/custom)
  stack stop php >/dev/null 2>&1
  start=$SECONDS
  id="$(stack run -d --no-deps php)"
  while [ "$(docker inspect -f '{{.State.Status}}' "$id")" != exited ] && [ $((SECONDS - start)) -lt 600 ]; do
    sleep 5
  done
  state="$(docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' "$id")"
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
    && plugin_link_is /var/www/html/plugins/magento && http_ok "$url/nl/"; then
    pass "local checkout is found without PLUGIN_PATH"
  else
    fail "local checkout is found without PLUGIN_PATH"
  fi
  if [ -d "$CHECKOUT/vendor/magento/framework" ] && in_php 'test -e generated/metadata/global.php' \
    && in_php 'bin/magento deploy:mode:show | grep -q production' && http_ok "$url/nl/"; then
    pass "local checkout with its own vendor/ compiles in production mode"
  else
    fail "local checkout with its own vendor/ compiles in production mode"
  fi
  echo "  Local checkout compile and start took $((SECONDS - start)) s"

  files="$(checkout_file_count)"
  stack exec -T php bash -c 'echo smoke-old-image > .image-id'
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  stack restart php >/dev/null
  if wait_ready "$since" && log_has_since "$since" 'Syncing the code of image' \
    && [ "$files" -gt 0 ] && [ "$(checkout_file_count)" = "$files" ]; then
    pass "image update keeps the files of the local checkout ($files)"
  else
    fail "image update keeps the files of the local checkout ($files before, $(checkout_file_count) after)"
  fi

  STACK_FILES=()
  COMPOSE_ENV=("${BASE_ENV[@]}")
  stack stop php >/dev/null 2>&1
  start=$SECONDS
  id="$(stack run -d --no-deps -e PLUGIN_VERSION=dev-does-not-exist php)"
  while [ "$(docker inspect -f '{{.State.Status}}' "$id")" != exited ] && [ $((SECONDS - start)) -lt 300 ]; do
    sleep 5
  done
  state="$(docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' "$id")"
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
  if wait_ready "$since" 60 && package_version_is myparcelnl/magento "$release" && http_ok "$url/nl/"; then
    pass "release after a bad branch"
  else
    fail "release after a bad branch"
  fi
}
