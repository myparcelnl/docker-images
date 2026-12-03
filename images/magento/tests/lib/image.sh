# shellcheck shell=bash
# The commands build, check and labels: they work on the image, without a stack. Sourced by smoke.sh.

# Prints the plugin and SDK versions that Composer installed as labels. A Dockerfile cannot set a label from a RUN result.
# build-magento.yml reads this output, so keep the format.
version_labels() {
  local image="$1" versions plugin sdk

  versions="$(in_image "$image" 'composer show --format=json myparcelnl/magento | jq -r .versions[0]; composer show --format=json myparcelnl/sdk | jq -r .versions[0]')"
  plugin="$(sed -n 1p <<<"$versions")"
  sdk="$(sed -n 2p <<<"$versions")"
  if [ -z "$plugin" ] || [ -z "$sdk" ]; then
    echo "Cannot read the plugin and SDK versions of $image" >&2
    return 1
  fi

  printf 'nl.myparcel.plugin.version=%s\nnl.myparcel.sdk.version=%s\n' "$plugin" "$sdk"
}

add_version_labels() {
  local image="$1" labels=() label

  while IFS= read -r label; do
    labels+=(--label "$label")
  done < <(version_labels "$image")

  echo "FROM $image" | docker build --quiet "${labels[@]}" --tag "$image" - >/dev/null
}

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
  add_version_labels "$image"
  echo "Build took $((SECONDS - start)) s"

  cmd_check "$magento" "$php"
}

cmd_check() {
  local magento="${1:?Usage: smoke.sh check <magento> <php>}" php="${2:?Usage: smoke.sh check <magento> <php>}"
  local image="$IMAGE_NAME:$magento-php$php" advisories compose_env

  require_pair "$magento" "$php"
  advisories="$(matrix_value "$magento" '.accepted_advisories // [] | tojson')"

  echo "Checking $image"
  check "php -v shows PHP $php" "$image" "php -v | grep -q '^PHP ${php//./\\.}\\.'"
  check "bin/magento --version shows $magento" "$image" "bin/magento --version | grep -qF 'Magento CLI $magento'"
  check "myparcelnl/magento is installed" "$image" 'composer show myparcelnl/magento'
  check "no MyParcelNL psr-4 entry in composer.json" "$image" \
    'test "$(jq "[.autoload[\"psr-4\"] // {} | keys[] | select(test(\"MyParcelNL\"))] | length" composer.json)" = 0'
  check "generated code exists" "$image" 'test -d generated/code'
  check "the link files of the seed are in pub/media" "$image" \
    'for f in $(jq -r ".[].link.file // empty" /var/www/seed/fixtures/products.json); do find pub/media/downloadable/files/links -name "$f" -size +0 | grep -q . || exit 1; done'
  check "the start refuses SEED_SOURCES=yes" "$image" \
    'SEED_SOURCES=yes timeout 20 /usr/local/lib/magento-scripts/entrypoint.sh 2>&1 | grep -q "SEED_SOURCES must be 0 or 1"'
  check "static content for luma pl_PL and backend da_DK" "$image" \
    'test -d pub/static/frontend/Magento/luma/pl_PL && test -d pub/static/adminhtml/Magento/backend/da_DK'
  check "no app/etc/env.php" "$image" 'test ! -e app/etc/env.php'
  check "no PayPal Braintree module is enabled" "$image" \
    '! bin/magento module:status | sed -n "/List of enabled modules/,/List of disabled modules/p" | grep -q "^PayPal_Braintree"'
  check "image ID marker in /opt/magento/.image-id" "$image" 'test -s .image-id'
  check "/var/www/html is empty" "$image" 'test -z "$(ls -A /var/www/html)"'
  check "php-fpm -t passes and listens on 0.0.0.0:9000" "$image" \
    'php-fpm -t && php-fpm -tt 2>&1 | grep -q "listen = 0.0.0.0:9000"'
  check "Composer accepts only the advisories in versions.json" "$image" \
    "test \"\$(jq -c '.config.policy.advisories[\"ignore-id\"] // []' composer.json)\" = '$advisories'"
  check "Composer audit and advisory blocking are on" "$image" "$COMPOSER_POLICY_ON"
  check "no repo.magento.com in auth.json or composer.json" "$image" \
    '! grep -qri "repo.magento.com" auth.json composer.json 2>/dev/null'
  # Without a mail server, msmtp must fail on the connection, not on its own options
  check "magento-sendmail passes valid options to msmtp" "$image" \
    'printf "To: a@example.com\nSubject: x\n\nx\n" | SMTP_HOST=127.0.0.1 magento-sendmail -t 2>&1 | grep -q "cannot connect to 127.0.0.1"'
  if docker image inspect --format '{{ index .Config.Labels "nl.myparcel.plugin.version" }} {{ index .Config.Labels "nl.myparcel.sdk.version" }}' "$image" \
    | grep -qE '^[0-9][^ ]* [0-9][^ ]*$'; then
    pass "plugin and SDK version labels"
  else
    fail "plugin and SDK version labels"
  fi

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
