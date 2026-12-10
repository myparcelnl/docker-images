# shellcheck shell=bash
# The command run: starts the image in the test stack and runs the checks. Sourced by smoke.sh.

# The default port is 8808: a local Traefik often uses 8080 for its dashboard
cmd_run() {
  local magento="${1:?Usage: smoke.sh run <magento> <php>}" php="${2:?Usage: smoke.sh run <magento> <php>}"
  local image="$IMAGE_NAME:$magento-php$php" port="${WEB_PORT:-8808}" since start
  local with_seed="${WITH_SEED:-1}" orders=0 quick=0

  case "${3:-}" in
    '') ;;
    --quick) quick=1 ;;
    *) echo "Usage: smoke.sh run <magento> <php> [--quick]" >&2; exit 2 ;;
  esac
  require_pair "$magento" "$php"

  # Without the seed module there are no orders
  [ "$with_seed" = 1 ] && orders="$SEED_ORDERS"

  PROJECT="magento-smoke-$(tr -c 'a-z0-9' '-' <<<"$magento-$php" | sed 's/-*$//')"
  BASE_ENV=(IMAGE="$image" WEB_PORT="$port" FULL_URL="http://localhost:$port" WITH_SEED="$with_seed"
    MARIADB_VERSION="$(matrix_value "$magento" .mariadb)" OPENSEARCH_VERSION="$(matrix_value "$magento" .opensearch)")
  COMPOSE_ENV=("${BASE_ENV[@]}")
  SMOKE_TMP="$(mktemp -d)"
  if [ "${SMOKE_KEEP:-0}" = 1 ]; then
    trap 'rm -rf "$SMOKE_TMP"' EXIT
  else
    trap 'stack down -v --remove-orphans >/dev/null 2>&1; rm -rf "$SMOKE_TMP"' EXIT
  fi

  stack down -v --remove-orphans >/dev/null 2>&1
  echo "Starting $image as project $PROJECT on port $port"
  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  SINCE_FIRST_START="$since"
  start=$SECONDS
  stack up -d --wait --wait-timeout 1200 || true
  if wait_ready "$since" 60; then
    pass "first start prints the ready line"
    FIRST_START_TIME=$((SECONDS - start))
    echo "  First start took $FIRST_START_TIME s"
  else
    fail "first start prints the ready line"
    echo "$failures check(s) failed"
    exit 1
  fi

  expect "GET / returns 200" http_ok "http://localhost:$port/"
  expect "GET /admin/ returns 200" http_ok "http://localhost:$port/admin/"
  expect "deploy mode is production" in_php 'bin/magento deploy:mode:show | grep -q production'
  expect "Magento_TwoFactorAuth is disabled" in_php 'bin/magento module:status Magento_TwoFactorAuth | grep -q "Module is disabled"'
  expect "PayPal_Braintree is disabled" in_php 'bin/magento module:status PayPal_Braintree | grep -q "Module is disabled"'
  expect "admin config page has the form and no Braintree system.js" config_page_without_braintree "http://localhost:$port"
  if [ "$with_seed" = 1 ]; then
    expect "MyParcelNL_DevSeed is enabled (WITH_SEED=1)" in_php 'bin/magento module:status MyParcelNL_DevSeed | grep -q "Module is enabled"'
  else
    expect "MyParcelNL_DevSeed is disabled (WITH_SEED=$with_seed)" in_php 'bin/magento module:status MyParcelNL_DevSeed | grep -q "Module is disabled"'
  fi
  expect "admin/captcha/enable = 0" config_is admin/captcha/enable 0
  expect "customer/captcha/enable = 0" config_is customer/captcha/enable 0
  expect "admin/security/password_is_forced = 0" config_is admin/security/password_is_forced 0
  expect "admin/security/password_lifetime = 0" config_is admin/security/password_lifetime 0
  expect "admin/security/session_lifetime = 86400" config_is admin/security/session_lifetime 86400
  expect "install marker is set" config_is dev/myparcel_image/install_complete 1
  if [ "$with_seed" = 1 ]; then
    seed_checks "http://localhost:$port"
  else
    expect "no orders" db_is "SELECT COUNT(*) FROM sales_order" 0
  fi

  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  start=$SECONDS
  stack restart php >/dev/null
  if wait_ready "$since" && no_install_since "$since" && db_is "SELECT COUNT(*) FROM sales_order" "$orders"; then
    pass "restart keeps state"
  else
    fail "restart keeps state"
  fi
  echo "  Restart took $((SECONDS - start)) s"

  if [ "$quick" = 1 ]; then
    echo "  SKIP  recreate, image update, FULL_URL, unfinished install, developer mode, search timeout and plugin modes (--quick)"
    finish_run
    return
  fi
  lifecycle_checks "$port" "$orders" "$with_seed"

  # The plugin mode checks open /nl/, a store view of the seed module
  if [ "$with_seed" = 1 ]; then
    plugin_mode_checks "$image" "$port"
  else
    echo "  SKIP  plugin mode checks (WITH_SEED=$with_seed)"
  fi

  finish_run
}
