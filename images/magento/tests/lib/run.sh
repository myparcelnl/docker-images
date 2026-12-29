# shellcheck shell=bash
# The command run: starts the image in the test stack and runs the checks. Sourced by smoke.sh.

# The default port is 8808: a local Traefik often uses 8080 for its dashboard
cmd_run() {
  local magento="${1:?Usage: smoke.sh run <magento> <php>}" php="${2:?Usage: smoke.sh run <magento> <php>}"
  local image="$IMAGE_NAME:php$php" port="${WEB_PORT:-8808}" since start quick=0

  case "${3:-}" in
    '') ;;
    --quick) quick=1 ;;
    *) echo "Usage: smoke.sh run <magento> <php> [--quick]" >&2; exit 2 ;;
  esac
  require_pair "$magento" "$php"

  PROJECT="magento-smoke-$(tr -c 'a-z0-9' '-' <<<"$magento-$php" | sed 's/-*$//')"
  BASE_ENV=(IMAGE="$image" MAGENTO_VERSION="$magento" WEB_PORT="$port" FULL_URL="http://localhost:$port"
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

  expect "GET /admin/ returns 200" http_ok "http://localhost:$port/admin/"
  expect "the admin page stores its session in var/session" in_php \
    'test "$(stat -c %U var/session)" = www-data && ls var/session/sess_* >/dev/null'
  expect "the start deploys the static content" styles_ok "http://localhost:$port/"
  expect "www-data can write the Composer cache" in_php 'test -w /tmp/.cache/composer'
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
  expect "the Composer policy of the code install is back after the plugin install" in_php \
    'diff <(jq -S ".config.policy" .magento-composer.json) <(jq -S ".config.policy" composer.json)'
  # Magento 2.4.8 and later send mail with Symfony mailer, which refuses a sendmail command without -t or -bs
  expect "Symfony mailer accepts the sendmail_path of PHP" in_php \
    "php -r 'require \"vendor/autoload.php\"; \$f = \"Symfony\\Component\\Mailer\\Transport\\NativeTransportFactory\";
      if (class_exists(\$f)) { \$d = \"Symfony\\Component\\Mailer\\Transport\\Dsn\"; (new \$f())->create(new \$d(\"native\", \"default\")); }'"
  expect "only the SDK may be a beta" in_php \
    'jq -e "(.\"minimum-stability\" // \"stable\") == \"stable\" and .require[\"myparcelnl/sdk\"] == \"@beta\"" composer.json >/dev/null'
  installed_code_checks "$magento"
  expect "admin/captcha/enable = 0" config_is admin/captcha/enable 0
  expect "customer/captcha/enable = 0" config_is customer/captcha/enable 0
  expect "admin/security/password_is_forced = 0" config_is admin/security/password_is_forced 0
  expect "admin/security/password_lifetime = 0" config_is admin/security/password_lifetime 0
  expect "admin/security/session_lifetime = 86400" config_is admin/security/session_lifetime 86400
  expect "install marker is set" config_is dev/myparcel_image/install_complete 1
  expect "the start installs the packages in plugins/extra" in_php \
    'test "$(readlink -f vendor/myparcelnl/smoke-extra-package)" = /var/www/html/plugins/extra/smoke'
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

  if [ "$quick" = 0 ]; then
    lifecycle_checks "$port"
    plugin_install_checks "$port"
    code_install_checks "$magento" "$image"
  else
    echo "  SKIP  recreate, version change, FULL_URL, admin password, unfinished install, developer mode, plugin install and code install (--quick)"
  fi
  # Last: Magento's cleanup empties pub/static of the shop
  expect "the static cleanup of Magento removes the deploy marker of the start" in_php \
    'touch pub/static/myparcel_deployed.txt && php -r "require \"app/bootstrap.php\"; \Magento\Framework\App\Bootstrap::create(BP, \$_SERVER)->getObjectManager()
      ->get(\Magento\Framework\App\State\CleanupFiles::class)->clearMaterializedViewFiles();" \
      && test ! -e pub/static/myparcel_deployed.txt'

  finish_run
}

# Checks of the code that the first start installed. The Composer checks read composer.json of the shop.
installed_code_checks() {
  local magento="$1" advisories
  local scripts='. /usr/local/lib/magento-scripts/_helpers.sh && . /usr/local/lib/magento-scripts/_plugin-install.sh'

  advisories="$(matrix_value "$magento" '.accepted_advisories // [] | tojson')"
  expect ".magento-version is $magento" in_php "test \"\$(cat .magento-version)\" = '$magento'"
  expect "bin/magento --version shows $magento" in_php "bin/magento --version | grep -qF 'Magento CLI $magento'"
  expect "the language packs of locales.sh" in_php \
    'for locale in $(/usr/local/lib/magento-scripts/build/locales.sh | grep -vx en_US); do composer show "community-engineering/language-${locale,,}" || exit 1; done'
  expect "Composer accepts only the advisories in versions.json" in_php \
    "test \"\$(jq -c '.config.policy.advisories[\"ignore-id\"] // []' composer.json)\" = '$advisories'"
  expect "Composer audit and advisory blocking are on" in_php "$COMPOSER_POLICY_ON"
  # The start goes on past a new advisory; CI must not
  expect "the install of Magento needs no advisory outside versions.json" \
    no_log_since 1970-01-01T00:00:00Z 'that versions.json does not accept'

  # A fixed ID: the real advisories of the shop change over time. Composer audit fails on a wrong ignore-id shape.
  expect "the start ignores a blocking advisory and keeps the accepted ones" in_php "
    $scripts && cp composer.json composer.lock /tmp/ && allow_advisories '[\"PKSA-0000-0000-0000\"]' /tmp/composer.json \
      && jq -e --argjson accepted '$advisories' '.config.policy.advisories[\"ignore-id\"]
        | .[\"PKSA-0000-0000-0000\"] == {reason: \"Ignored by the plugin install of the start\", \"on-block\": true, \"on-audit\": false}
          and (keys - [\"PKSA-0000-0000-0000\"]) == (\$accepted | sort)' /tmp/composer.json \
      && COMPOSER=/tmp/composer.json composer audit --locked --format=json | jq -e .advisories"
  expect "the start puts back the Composer policy after the plugin install" in_php "
    $scripts && cp composer.json /tmp/composer.json && policy=\"\$(jq -c '.config.policy // null' composer.json)\" \
      && allow_advisories '[\"PKSA-0000-0000-0000\"]' /tmp/composer.json && restore_policy \"\$policy\" /tmp/composer.json \
      && diff <(jq -S . composer.json) <(jq -S . /tmp/composer.json) \
      && echo '{\"config\":{}}' > /tmp/empty.json && allow_advisories '[\"PKSA-0000-0000-0000\"]' /tmp/empty.json \
      && restore_policy null /tmp/empty.json && jq -e '.config == {}' /tmp/empty.json"
  expect "no repo.magento.com in auth.json or composer.json" in_php \
    '! grep -qri "repo.magento.com" auth.json composer.json 2>/dev/null'
}
