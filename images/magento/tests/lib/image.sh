# shellcheck shell=bash
# The commands build and check: they work on the image, without a stack. Sourced by smoke.sh.

# Not `//`: it also replaces false. Fails when composer.json turns off the advisory block or the audit (Composer 2.10
# "policy"), or when COMPOSER_NO_AUDIT or COMPOSER_NO_SECURITY_BLOCKING is set.
read -r -d '' COMPOSER_POLICY_ON <<'EOF2' || true
[ -z "${COMPOSER_NO_AUDIT:-}" ] && [ -z "${COMPOSER_NO_SECURITY_BLOCKING:-}" ] && jq -e '
  def at(p): try getpath(p) catch null;
  (.config // {}) as $c
  | ($c | at(["policy"])) != false
  and ($c | at(["policy", "advisories"])) != false
  and ($c | at(["policy", "advisories", "block"])) != false
  and (($c | at(["policy", "advisories", "audit"])) as $a | $a == null or $a == "fail")
  and ($c | at(["audit", "block-insecure"])) != false
  and (($c | at(["audit", "ignore"])) as $i | $i == null or $i == [])' composer.json
EOF2

cmd_build() {
  local magento="${1:?Usage: smoke.sh build <magento> <php>}" php="${2:?Usage: smoke.sh build <magento> <php>}"
  local image="$IMAGE_NAME:$magento-php$php" start

  require_pair "$magento" "$php"
  echo "Building $image"
  start=$SECONDS
  docker build \
    --build-arg "MAGENTO_VERSION=$magento" \
    --build-arg "PHP_VERSION=$php" \
    --tag "$image" \
    "$IMAGE_DIR"
  echo "Build took $((SECONDS - start)) s"

  cmd_check "$magento" "$php"
}

cmd_check() {
  local magento="${1:?Usage: smoke.sh check <magento> <php>}" php="${2:?Usage: smoke.sh check <magento> <php>}"
  local image="$IMAGE_NAME:$magento-php$php" advisories compose_env
  local scripts='. /usr/local/lib/magento-scripts/_helpers.sh && . /usr/local/lib/magento-scripts/_plugin-install.sh'

  require_pair "$magento" "$php"
  advisories="$(matrix_value "$magento" '.accepted_advisories // [] | tojson')"

  echo "Checking $image"
  check "php -v shows PHP $php" "$image" "php -v | grep -q '^PHP ${php//./\\.}\\.'"
  check "bin/magento --version shows $magento" "$image" "bin/magento --version | grep -qF 'Magento CLI $magento'"
  check "myparcelnl/magento is not in the image" "$image" '! composer show myparcelnl/magento'
  check "no MyParcelNL psr-4 entry in composer.json" "$image" \
    'test "$(jq "[.autoload[\"psr-4\"] // {} | keys[] | select(test(\"MyParcelNL\"))] | length" composer.json)" = 0'
  check "no compiled code and no static content" "$image" \
    'test ! -e generated/metadata/global.php && test -z "$(ls -A pub/static | grep -vx .htaccess)"'
  check "the language packs of locales.sh" "$image" \
    'for locale in $(/usr/local/lib/magento-scripts/build/locales.sh | grep -vx en_US); do composer show "community-engineering/language-${locale,,}" || exit 1; done'
  check "the start refuses the default admin password on a public FULL_URL" "$image" \
    'FULL_URL=https://shop.example.com timeout 20 /usr/local/lib/magento-scripts/entrypoint.sh 2>&1 | grep -q "is not a local address"'
  check "local and public FULL_URL hosts" "$image" \
    '. /usr/local/lib/magento-scripts/_helpers.sh \
      && is_local_url http://localhost:8808 && is_local_url http://127.0.0.1 && is_local_url http://192.168.1.5:8808/ \
      && is_local_url http://10.0.0.2 && is_local_url http://172.20.0.1 && is_local_url https://magento.dev.myparcel.nl \
      && ! is_local_url https://shop.example.com && ! is_local_url http://172.32.0.1 && ! is_local_url https://x.trycloudflare.com \
      && is_local_url "http://[::1]:8808" && is_local_url http://LOCALHOST && ! is_local_url https://10.shop.example.com \
      && ! is_local_url https://127.0.0.1.nip.io'
  check "the static cleanup of Magento removes the deploy marker of the start" "$image" \
    'touch pub/static/myparcel_deployed.txt && php -r "require \"app/bootstrap.php\"; \Magento\Framework\App\Bootstrap::create(BP, \$_SERVER)->getObjectManager()
      ->get(\Magento\Framework\App\State\CleanupFiles::class)->clearMaterializedViewFiles();" \
      && test ! -e pub/static/myparcel_deployed.txt'
  check "no app/etc/env.php" "$image" 'test ! -e app/etc/env.php'
  check "no PayPal Braintree module is enabled" "$image" \
    '! bin/magento module:status | sed -n "/List of enabled modules/,/List of disabled modules/p" | grep -q "^PayPal_Braintree"'
  check "build stamp in /opt/magento/.build-stamp" "$image" 'test -s .build-stamp'
  check "/var/www/html is empty" "$image" 'test -z "$(ls -A /var/www/html)"'
  check "php-fpm -t passes and listens on port 9000" "$image" \
    'php-fpm -t && php-fpm -tt 2>&1 | grep -q "listen = 9000"'
  check "session.gc_probability is 0 in the CLI and in FPM" "$image" \
    'php -i | grep "^session.gc_probability => 0 => 0\$" >/dev/null && php-fpm -i | grep "^session.gc_probability => 0 => 0\$" >/dev/null'
  check "session.save_path is var/session in the CLI and in FPM" "$image" \
    'php -i | grep "^session.save_path => /var/www/html/var/session => /var/www/html/var/session\$" >/dev/null \
      && php-fpm -i | grep "^session.save_path => /var/www/html/var/session => /var/www/html/var/session\$" >/dev/null'
  check "Composer accepts only the advisories in versions.json" "$image" \
    "test \"\$(jq -c '.config.policy.advisories[\"ignore-id\"] // []' composer.json)\" = '$advisories'"
  check "Composer audit and advisory blocking are on" "$image" "$COMPOSER_POLICY_ON"
  # A fixed ID: the real advisories of the image change over time. Composer audit fails on a wrong ignore-id shape.
  check "the start ignores a blocking advisory and keeps the accepted ones" "$image" "
    $scripts && cp composer.json composer.lock /tmp/ && allow_advisories '[\"PKSA-0000-0000-0000\"]' /tmp/composer.json \
      && jq -e --argjson accepted '$advisories' '.config.policy.advisories[\"ignore-id\"]
        | .[\"PKSA-0000-0000-0000\"] == {reason: \"Ignored by the plugin install of the start\", \"on-block\": true, \"on-audit\": false}
          and (keys - [\"PKSA-0000-0000-0000\"]) == (\$accepted | sort)' /tmp/composer.json \
      && COMPOSER=/tmp/composer.json composer audit --locked --format=json | jq -e .advisories"
  check "the start puts back the Composer policy after the plugin install" "$image" "
    $scripts && cp composer.json /tmp/composer.json && policy=\"\$(jq -c '.config.policy // null' composer.json)\" \
      && allow_advisories '[\"PKSA-0000-0000-0000\"]' /tmp/composer.json && restore_policy \"\$policy\" /tmp/composer.json \
      && diff <(jq -S . composer.json) <(jq -S . /tmp/composer.json) \
      && echo '{\"config\":{}}' > /tmp/empty.json && allow_advisories '[\"PKSA-0000-0000-0000\"]' /tmp/empty.json \
      && restore_policy null /tmp/empty.json && jq -e '.config == {}' /tmp/empty.json"
  # phpmailer/phpmailer 6.0.0 stands in for a package with a new advisory. The checks run as www-data, without runuser.
  check "the start reads the blocking advisory IDs from the Composer output" "$image" "
    $scripts && cd \"\$(mktemp -d)\" && echo '{}' > composer.json \
      && ! composer require --dry-run --no-progress phpmailer/phpmailer:6.0.0 > out 2>&1 \
      && blocked_advisories out | grep -qE '^PKSA-[0-9a-z]{4}-[0-9a-z]{4}-[0-9a-z]{4}( |\$)' \
      && echo 'affected by security advisories (\"GHSA-2x4m-9wpq-hj5x\", \"CVE-2026-1234\")' > other \
      && test \"\$(blocked_advisories other)\" = 'CVE-2026-1234 GHSA-2x4m-9wpq-hj5x'"
  check "the start installs a package that an advisory blocks, with a warning, and puts back the policy" "$image" "
    $scripts && as_www() { \"\$@\"; } && cd \"\$(mktemp -d)\" && echo '{}' > composer.json \
      && COMPOSER_PACKAGES=(phpmailer/phpmailer:6.0.0) && require_packages out > log 2>&1 \
      && grep -q 'WARNING: the security advisories PKSA-' log && test -d vendor/phpmailer/phpmailer \
      && jq -e '.config.policy == null' composer.json"
  check "the start fails on a Composer error that is not an advisory" "$image" "
    $scripts && as_www() { \"\$@\"; } && cd \"\$(mktemp -d)\" && echo '{}' > composer.json \
      && COMPOSER_PACKAGES=(myparcelnl/no-such-package) && ! require_packages out > log 2>&1 && ! grep -q WARNING log"
  check "no repo.magento.com in auth.json or composer.json" "$image" \
    '! grep -qri "repo.magento.com" auth.json composer.json 2>/dev/null'
  # Without a mail server, msmtp must fail on the connection, not on its own options
  check "magento-sendmail passes valid options to msmtp" "$image" \
    'printf "To: a@example.com\nSubject: x\n\nx\n" | SMTP_HOST=127.0.0.1 magento-sendmail -t 2>&1 | grep -q "cannot connect to 127.0.0.1"'
  compose_env=(IMAGE="$image" MARIADB_VERSION="$(matrix_value "$magento" .mariadb)" OPENSEARCH_VERSION="$(matrix_value "$magento" .opensearch)")
  if env "${compose_env[@]}" docker compose -f "$IMAGE_DIR/tests/compose.yml" config --quiet; then
    pass "tests/compose.yml is valid"
  else
    fail "tests/compose.yml is valid"
  fi

  docker image inspect --format 'Labels: {{ json .Config.Labels }}' "$image"
  docker image ls --format 'Size: {{ .Size }}' "$image"

  finish_run
}
