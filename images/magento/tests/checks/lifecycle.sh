# shellcheck shell=bash
# Checks of the start in other situations: recreate, image update, new FULL_URL, unfinished install,
# developer mode and a search timeout. Sourced by smoke.sh.

lifecycle_checks() {
  local port="$1" orders="$2" with_seed="$3" since start id env_sum state

  stack down >/dev/null 2>&1
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  start=$SECONDS
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  if wait_ready "$since" 60 && no_install_since "$since" && http_ok "http://localhost:$port/" \
    && db_is "SELECT COUNT(*) FROM sales_order" "$orders"; then
    pass "recreate keeps state"
  else
    fail "recreate keeps state"
  fi
  echo "  Recreate took $((SECONDS - start)) s"

  stack exec -T php bash -c 'touch vendor/smoke-marker && echo smoke-old-image > .image-id'
  env_sum="$(stack exec -T php md5sum app/etc/env.php)"
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  start=$SECONDS
  stack restart php >/dev/null
  if wait_ready "$since" \
    && stack exec -T php bash -c 'test ! -e vendor/smoke-marker && cmp -s .image-id /opt/magento/.image-id' \
    && [ "$(stack exec -T php md5sum app/etc/env.php)" = "$env_sum" ] \
    && http_ok "http://localhost:$port/"; then
    pass "image update syncs code"
  else
    fail "image update syncs code"
  fi
  echo "  Start after image update took $((SECONDS - start)) s"
  expect "image update flushes the cache" log_has_since "$since" 'bin/magento cache:flush'
  if [ "$with_seed" != 1 ]; then
    # The sync brings config.php of the image, with the seed module enabled
    expect "image update disables the seed module again" log_has_since "$since" 'bin/magento module:disable'
    expect "image update compiles DI again" in_php 'test -e generated/metadata/global.php'
    expect "MyParcelNL_DevSeed stays disabled" in_php 'bin/magento module:status MyParcelNL_DevSeed | grep -q "Module is disabled"'
  fi

  COMPOSE_ENV+=(FULL_URL="http://127.0.0.1:$port")
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  if wait_ready "$since" 60 \
    && config_is web/unsecure/base_url "http://127.0.0.1:$port/" \
    && config_is web/secure/base_url "http://127.0.0.1:$port/" \
    && http_ok "http://127.0.0.1:$port/"; then
    pass "new FULL_URL"
  else
    fail "new FULL_URL"
  fi

  stack exec -T db mariadb -umagento -pmagento magento -e \
    "DELETE FROM core_config_data WHERE path = 'dev/myparcel_image/install_complete'"
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  stack restart php >/dev/null
  state="$(wait_exit)"
  if [ "$state" = "exited 1" ] && log_has_since "$since" 'A previous install did not finish'; then
    pass "unfinished install stops the start"
  else
    fail "unfinished install stops the start ($state)"
  fi
  stack exec -T db mariadb -umagento -pmagento magento -e \
    "INSERT INTO core_config_data (scope, scope_id, path, value) VALUES ('default', 0, 'dev/myparcel_image/install_complete', '1')"

  COMPOSE_ENV+=(MAGENTO_MODE=developer)
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  wait_ready "$since" 60 >/dev/null 2>&1 || true
  stack exec -T php bash -c 'echo smoke-old-image > .image-id'
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  stack restart php >/dev/null
  if wait_ready "$since" \
    && ! log_has_since "$since" 'deploy:mode:set' \
    && stack exec -T php bash -c 'test ! -e generated/metadata/global.php && test -z "$(ls pub/static)" && test -e pub/static/.htaccess'; then
    pass "image update in developer mode removes the compiled files"
  else
    fail "image update in developer mode removes the compiled files"
  fi

  start=$SECONDS
  id="$(stack run -d --no-deps -e OPENSEARCH_HOST=does-not-exist php)"
  while [ "$(docker inspect -f '{{.State.Status}}' "$id")" != exited ] && [ $((SECONDS - start)) -lt 300 ]; do
    sleep 5
  done
  if [ "$(docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' "$id")" != "exited 0" ] \
    && [ "$(docker inspect -f '{{.State.Status}}' "$id")" = exited ] \
    && grep -q OpenSearch <<<"$(docker logs "$id" 2>&1)" \
    && grep -q memory <<<"$(docker logs "$id" 2>&1)"; then
    pass "search timeout stops the start"
  else
    fail "search timeout stops the start"
  fi
  echo "  Search timeout took $((SECONDS - start)) s"
  docker logs --tail 2 "$id"
  docker rm -f "$id" >/dev/null
}
