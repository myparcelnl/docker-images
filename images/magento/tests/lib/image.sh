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
  local php="${1:?Usage: smoke.sh build <php>}"
  local image="$IMAGE_NAME:php$php" start

  require_php "$php"
  echo "Building $image"
  start=$SECONDS
  docker build \
    --build-arg "PHP_VERSION=$php" \
    --tag "$image" \
    "$IMAGE_DIR"
  echo "Build took $((SECONDS - start)) s"

  cmd_check "$php"
}

cmd_check() {
  local php="${1:?Usage: smoke.sh check <php>}"
  local image="$IMAGE_NAME:php$php" magento compose_env
  # pipefail as in entrypoint.sh: require_packages needs the exit code of composer, not of tee
  local scripts='set -o pipefail && . /usr/local/lib/magento-scripts/_helpers.sh && . /usr/local/lib/magento-scripts/_plugin-install.sh'

  require_php "$php"
  magento="$(jq -r --arg php "$php" '[.[] | select(.php | index($php))][-1].magento' "$VERSIONS_FILE")"

  echo "Checking $image"
  check "php -v shows PHP $php" "$image" "php -v | grep -q '^PHP ${php//./\\.}\\.'"
  check "no Magento code in the image" "$image" 'test ! -e /opt/magento && test -z "$(ls -A /var/www/html)"'
  check "the start refuses a Magento version that versions.json does not have for this PHP" "$image" \
    'MAGENTO_VERSION=2.4.0 timeout 20 /usr/local/lib/magento-scripts/entrypoint.sh 2>&1 | grep -q "is not in versions.json for PHP"'
  check "the start refuses an empty MAGENTO_VERSION" "$image" \
    'MAGENTO_VERSION= timeout 20 /usr/local/lib/magento-scripts/entrypoint.sh 2>&1 | grep -q "Set MAGENTO_VERSION"'
  check "the start resolves a minor MAGENTO_VERSION to its version in versions.json" "$image" \
    ". /usr/local/lib/magento-scripts/_helpers.sh && . /usr/local/lib/magento-scripts/_code.sh \
      && MAGENTO_VERSION=${magento%-p*} && check_version_pair && test \"\$MAGENTO_VERSION\" = $magento"
  check "the start keeps an installed Magento version that versions.json no longer has, with a warning" "$image" \
    '. /usr/local/lib/magento-scripts/_helpers.sh && . /usr/local/lib/magento-scripts/_code.sh \
      && cd "$(mktemp -d)" && echo 2.4.0 > .magento-version && MAGENTO_VERSION=2.4.0 \
      && check_version_pair > out 2>&1 && grep -q "WARNING: Magento 2.4.0 is not in versions.json" out'
  check "the start refuses the default admin password on a public FULL_URL" "$image" \
    'FULL_URL=https://shop.example.com timeout 20 /usr/local/lib/magento-scripts/entrypoint.sh 2>&1 | grep -q "is not a local address"'
  check "local and public FULL_URL hosts" "$image" \
    '. /usr/local/lib/magento-scripts/_helpers.sh \
      && is_local_url http://localhost:8808 && is_local_url http://127.0.0.1 && is_local_url http://192.168.1.5:8808/ \
      && is_local_url http://10.0.0.2 && is_local_url http://172.20.0.1 && is_local_url https://magento.dev.myparcel.nl \
      && ! is_local_url https://shop.example.com && ! is_local_url http://172.32.0.1 && ! is_local_url https://x.trycloudflare.com \
      && is_local_url "http://[::1]:8808" && is_local_url http://LOCALHOST && ! is_local_url https://10.shop.example.com \
      && ! is_local_url https://127.0.0.1.nip.io'
  check "php-fpm -t passes and listens on port 9000" "$image" \
    'php-fpm -t && php-fpm -tt 2>&1 | grep -q "listen = 9000"'
  check "session.gc_probability is 0 in the CLI and in FPM" "$image" \
    'php -i | grep "^session.gc_probability => 0 => 0\$" >/dev/null && php-fpm -i | grep "^session.gc_probability => 0 => 0\$" >/dev/null'
  check "session.save_path is var/session in the CLI and in FPM" "$image" \
    'php -i | grep "^session.save_path => /var/www/html/var/session => /var/www/html/var/session\$" >/dev/null \
      && php-fpm -i | grep "^session.save_path => /var/www/html/var/session => /var/www/html/var/session\$" >/dev/null'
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
  check "a failing FIRST_INSTALL_COMMAND stops the start" "$image" \
    '. /usr/local/lib/magento-scripts/_helpers.sh && . /usr/local/lib/magento-scripts/_magento.sh && as_www() { "$@"; } \
      && ! (FIRST_INSTALL_COMMAND="exit 3" run_first_install_command) > out 2>&1 && grep -q "FIRST_INSTALL_COMMAND failed: exit 3" out'
  # Without a mail server, msmtp must fail on the connection, not on its own options
  check "the sendmail_path of PHP passes valid options to msmtp" "$image" \
    'printf "To: a@example.com\nSubject: x\n\nx\n" | SMTP_HOST=127.0.0.1 sh -c "$(php -r "echo ini_get(\"sendmail_path\");")" 2>&1 \
      | grep -q "cannot connect to 127.0.0.1"'
  if [ "$(docker image inspect --format '{{json .Config.Cmd}}' "$image")" = '["/usr/local/lib/magento-scripts/entrypoint.sh"]' ]; then
    pass "the image starts with entrypoint.sh"
  else
    fail "the image starts with entrypoint.sh"
  fi
  compose_env=(IMAGE="$image" MAGENTO_VERSION="$magento" MARIADB_VERSION="$(matrix_value "$magento" .mariadb)" OPENSEARCH_VERSION="$(matrix_value "$magento" .opensearch)")
  if env "${compose_env[@]}" docker compose -f "$IMAGE_DIR/tests/compose.yml" config --quiet; then
    pass "tests/compose.yml is valid"
  else
    fail "tests/compose.yml is valid"
  fi

  docker image inspect --format 'Labels: {{ json .Config.Labels }}' "$image"
  docker image ls --format 'Size: {{ .Size }}' "$image"

  finish_run
}
