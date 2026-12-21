# shellcheck shell=bash
# The command run: starts the image in the test stack and runs the checks. Sourced by smoke.sh.

# The default port is 8808: a local Traefik often uses 8080 for its dashboard
cmd_run() {
  local magento="${1:?Usage: smoke.sh run <magento> <php>}" php="${2:?Usage: smoke.sh run <magento> <php>}"
  local image="$IMAGE_NAME:$magento-php$php" port="${WEB_PORT:-8808}" since start quick=0

  case "${3:-}" in
    '') ;;
    --quick) quick=1 ;;
    *) echo "Usage: smoke.sh run <magento> <php> [--quick]" >&2; exit 2 ;;
  esac
  require_pair "$magento" "$php"

  PROJECT="magento-smoke-$(tr -c 'a-z0-9' '-' <<<"$magento-$php" | sed 's/-*$//')"
  BASE_ENV=(IMAGE="$image" WEB_PORT="$port" FULL_URL="http://localhost:$port"
    MARIADB_VERSION="$(matrix_value "$magento" .mariadb)" OPENSEARCH_VERSION="$(matrix_value "$magento" .opensearch)")
  COMPOSE_ENV=("${BASE_ENV[@]}")
  SMOKE_TMP="$(mktemp -d)"
  if [ "${SMOKE_KEEP:-0}" = 1 ]; then
    trap 'rm -rf "$SMOKE_TMP"' EXIT
  else
    trap 'stack down -v --remove-orphans >/dev/null 2>&1; rm -rf "$SMOKE_TMP"' EXIT
  fi

  stack down -v --remove-orphans >/dev/null 2>&1
  # Otherwise web does not start, and the checks test the other server on that port
  if (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
    echo "Port $port is in use, for example by a stack that SMOKE_KEEP=1 kept. Stop it, or set WEB_PORT." >&2
    exit 1
  fi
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
  expect "the admin page stores its session in var/session" in_php \
    'test "$(stat -c %U var/session)" = www-data && ls var/session/sess_* >/dev/null'
  expect "the start deploys the static content" styles_ok "http://localhost:$port/"
  expect "deploy mode is production" in_php 'bin/magento deploy:mode:show | grep -q production'
  expect "the start installs a plugin release" in_php \
    'composer show --format=json myparcelnl/magento | jq -re ".versions[0]" | grep -qE "^v?[0-9]+\.[0-9]+\.[0-9]+"'
  expect "MyParcelNL_Magento is enabled" in_php 'bin/magento module:status MyParcelNL_Magento | grep -q "Module is enabled"'
  expect "Magento_TwoFactorAuth is disabled" in_php 'bin/magento module:status Magento_TwoFactorAuth | grep -q "Module is disabled"'
  expect "PayPal_Braintree is disabled" in_php 'bin/magento module:status PayPal_Braintree | grep -q "Module is disabled"'
  # Not expect: the check prints the failed step to stderr
  if config_page_without_braintree "http://localhost:$port" >/dev/null; then
    pass "admin config page has the form and no Braintree system.js"
  else
    fail "admin config page has the form and no Braintree system.js"
  fi
  expect "the Composer policy of the image is back after the plugin install" in_php \
    'diff <(jq -S ".config.policy" /opt/magento/composer.json) <(jq -S ".config.policy" composer.json)'
  expect "admin/captcha/enable = 0" config_is admin/captcha/enable 0
  expect "customer/captcha/enable = 0" config_is customer/captcha/enable 0
  expect "admin/security/password_is_forced = 0" config_is admin/security/password_is_forced 0
  expect "admin/security/password_lifetime = 0" config_is admin/security/password_lifetime 0
  expect "admin/security/session_lifetime = 86400" config_is admin/security/session_lifetime 86400
  expect "install marker is set" config_is dev/myparcel_image/install_complete 1
  expect "the start installs EXTRA_PACKAGES and the packages in plugins/extra" in_php \
    'jq -e ".require[\"psr/link\"]" composer.json && test "$(readlink -f vendor/myparcelnl/smoke-extra-package)" = /var/www/html/plugins/extra/smoke'
  expect "the first install runs FIRST_INSTALL_COMMAND" in_php 'test -e var/first-install-command-ran'

  since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  start=$SECONDS
  stack restart php >/dev/null
  if wait_ready "$since" && no_install_since "$since" && ! log_has_since "$since" 'composer require'; then
    pass "restart keeps state"
  else
    fail "restart keeps state"
  fi
  echo "  Restart took $((SECONDS - start)) s"

  if [ "$quick" = 1 ]; then
    echo "  SKIP  recreate, image update, FULL_URL, admin password, unfinished install, developer mode, search timeout and plugin install (--quick)"
    finish_run
    return
  fi
  lifecycle_checks "$port"
  plugin_install_checks "$port"

  finish_run
}
