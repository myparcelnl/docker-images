# shellcheck shell=bash
# Checks of the start in other situations: recreate, image update, new FULL_URL, admin password, unfinished install,
# missing env.php, developer mode and a search timeout. Sourced by smoke.sh.

lifecycle_checks() {
  local port="$1" since start id env_sum state reason code

  stack down >/dev/null 2>&1
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  start=$SECONDS
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  if wait_ready "$since" 60 && no_install_since "$since" && http_ok "http://localhost:$port/"; then
    pass "recreate keeps state"
  else
    fail "recreate keeps state"
  fi
  echo "  Recreate took $((SECONDS - start)) s"

  stack exec -T php bash -c 'touch vendor/smoke-marker && echo smoke-old-image > .build-stamp'
  env_sum="$(stack exec -T php md5sum app/etc/env.php)"
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  start=$SECONDS
  stack restart php >/dev/null
  reason=""
  if ! wait_ready "$since"; then
    reason="no ready line"
  elif ! stack exec -T php test ! -e vendor/smoke-marker; then
    reason="vendor/ of the old image is still there"
  elif ! stack exec -T php cmp -s .build-stamp /opt/magento/.build-stamp; then
    reason=".build-stamp is not the one of the new image"
  elif [ "$(stack exec -T php md5sum app/etc/env.php)" != "$env_sum" ]; then
    reason="app/etc/env.php changed"
  else
    # curl prints 000 and fails when it cannot connect: that must be a FAIL line, not the end of the run
    code="$(http_code "http://localhost:$port/")" || true
    if [ "$code" != 200 ]; then
      reason="GET / returned HTTP $code"
      magento_error_report
    fi
  fi
  if [ -z "$reason" ]; then
    pass "image update copies the code"
  else
    fail "image update copies the code ($reason)"
  fi
  echo "  Start after image update took $((SECONDS - start)) s"
  expect "image update installs the plugin again" log_has_since "$since" 'composer require myparcelnl/magento'
  expect "image update compiles DI again" in_php 'test -e generated/metadata/global.php'
  expect "image update deploys the static content again" styles_ok "http://localhost:$port/"
  expect "image update flushes the cache" log_has_since "$since" 'bin/magento cache:flush'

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

  admin_password_checks "$port"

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

  stack run --rm --no-deps --entrypoint mv php app/etc/env.php app/etc/env.php.smoke >/dev/null
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  stack restart php >/dev/null
  state="$(wait_exit)"
  if [ "$state" = "exited 1" ] && log_has_since "$since" 'app/etc/env.php is missing'; then
    pass "a missing env.php on an installed database stops the start"
  else
    fail "a missing env.php on an installed database stops the start ($state)"
  fi
  stack run --rm --no-deps --entrypoint mv php app/etc/env.php.smoke app/etc/env.php >/dev/null

  COMPOSE_ENV+=(MAGENTO_MODE=developer)
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  wait_ready "$since" 60 >/dev/null 2>&1 || true
  stack exec -T php bash -c 'echo smoke-old-image > .build-stamp'
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  stack restart php >/dev/null
  if wait_ready "$since" \
    && ! log_has_since "$since" 'deploy:mode:set' \
    && stack exec -T php bash -c 'test ! -e generated/metadata/global.php && test -z "$(ls pub/static)" && test -e pub/static/.htaccess'; then
    pass "image update in developer mode leaves no compiled files"
  else
    fail "image update in developer mode leaves no compiled files"
  fi

  start=$SECONDS
  id="$(stack run -d --no-deps -e OPENSEARCH_HOST=does-not-exist php)"
  state="$(wait_exit "$id" 300)"
  if [ "${state% *}" = exited ] && [ "$state" != "exited 0" ] \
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

# A private address counts as local, so 192.0.2.1 (TEST-NET-1, RFC 5737) stands in for a public FULL_URL.
# Ends with the stack back on its own FULL_URL. The password of the admin user stays changed.
admin_password_checks() {
  local port="$1" since state id

  stack stop php >/dev/null 2>&1
  id="$(stack run -d --no-deps -e FULL_URL=http://192.0.2.1 php)"
  state="$(wait_exit "$id" 60)"
  if [ "$state" = "exited 1" ] && grep -q 'is not a local address' <<<"$(docker logs "$id" 2>&1)"; then
    pass "the start refuses the default admin password on a public FULL_URL"
  else
    fail "the start refuses the default admin password on a public FULL_URL ($state)"
  fi
  docker rm -f "$id" >/dev/null

  COMPOSE_ENV+=(FULL_URL=http://192.0.2.1 ADMIN_PASSWORD=smoke-test-123)
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  if wait_ready "$since" 60 && log_has_since "$since" 'bin/magento admin:user:create' \
    && in_php 'php -r '\''require "app/bootstrap.php"; $om = \Magento\Framework\App\Bootstrap::create(BP, $_SERVER)->getObjectManager();
      $user = $om->create(\Magento\User\Model\User::class)->loadByUsername("admin");
      exit($om->get(\Magento\Framework\Encryption\EncryptorInterface::class)->isValidHash("smoke-test-123", $user->getPassword()) ? 0 : 1);'\'; then
    pass "a public FULL_URL applies ADMIN_PASSWORD to the existing admin user"
  else
    fail "a public FULL_URL applies ADMIN_PASSWORD to the existing admin user"
  fi

  # Back to the default password, so that the later checks can log in
  COMPOSE_ENV+=(ADMIN_PASSWORD=admin123 FULL_URL="http://127.0.0.1:$port")
  stack exec -T php bash -c 'runuser -u www-data -- php bin/magento admin:user:create --admin-user=admin \
    --admin-password=admin123 --admin-email=admin@example.com --admin-firstname=Admin --admin-lastname=MyParcel' >/dev/null
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  stack up -d --wait --wait-timeout 1200 >/dev/null 2>&1 || true
  wait_ready "$since" 60 >/dev/null || fail "start after the admin password checks"
}
