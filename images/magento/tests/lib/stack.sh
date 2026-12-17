# shellcheck shell=bash
# Helpers for the test stack of tests/compose.yml. Sourced by smoke.sh.

# Runs docker compose for the test stack of the current pair. Needs COMPOSE_ENV and PROJECT.
STACK_FILES=()

stack() {
  env "${COMPOSE_ENV[@]}" docker compose -p "$PROJECT" -f "$IMAGE_DIR/tests/compose.yml" ${STACK_FILES[@]+"${STACK_FILES[@]}"} "$@"
}

# Waits until the php container printed the ready line after the given time, or stopped.
wait_ready() {
  local since="$1" timeout="${2:-1200}" start=$SECONDS id

  while [ $((SECONDS - start)) -lt "$timeout" ]; do
    id="$(stack ps -a -q php)"
    if [ -n "$id" ]; then
      grep -q 'Magento is ready at ' <<<"$(docker logs --since "$since" "$id" 2>&1)" && return 0
      [ "$(docker inspect -f '{{.State.Status}}' "$id")" = exited ] && break
    fi
    sleep 5
  done
  echo "php did not print the ready line; last log lines:" >&2
  [ -n "$id" ] && docker logs --tail 30 "$id" >&2
  return 1
}

php_logs_since() {
  docker logs --since "$1" "$(stack ps -a -q php)" 2>&1
}

in_php() {
  stack exec -T --user www-data php bash -c "$1"
}

config_value() {
  stack exec -T db mariadb -umagento -pmagento magento -N -e \
    "SELECT value FROM core_config_data WHERE scope = 'default' AND scope_id = 0 AND path = '$1'"
}

http_ok() {
  [ "$(curl -sS -o /dev/null -w '%{http_code}' "$1")" = 200 ]
}

# The page gives 200 also when pub/static is empty, so this follows its stylesheet link.
styles_ok() {
  local css

  css="$(curl -fsS --max-time 30 "$1" | grep -oE 'href="[^"]*/css/styles-m\.css"' | head -1 | sed 's/^href="//; s/"$//')"
  [ -n "$css" ] && http_ok "$css"
}

config_is() {
  [ "$(config_value "$1")" = "$2" ]
}

db_value() {
  stack exec -T db mariadb -umagento -pmagento magento -N -e "$1"
}

db_is() {
  [ "$(db_value "$1")" = "$2" ]
}

db_at_least() {
  [ "$(db_value "$1")" -ge "$2" ]
}

# Checks the effective config value of a store view: store scope, else website scope, else default scope.
# bin/magento config:show --scope=stores shows only a value set on the store scope itself.
store_config_is() {
  [ "$(db_value "SELECT COALESCE(
      (SELECT c.value FROM core_config_data c WHERE c.scope = 'stores' AND c.scope_id = s.store_id AND c.path = '$2'),
      (SELECT c.value FROM core_config_data c WHERE c.scope = 'websites' AND c.scope_id = s.website_id AND c.path = '$2'),
      (SELECT c.value FROM core_config_data c WHERE c.scope = 'default' AND c.scope_id = 0 AND c.path = '$2'))
    FROM store s WHERE s.code = '$1'")" = "$3" ]
}

# Takes store:locale pairs.
store_locales_are() {
  local pair
  for pair in "$@"; do
    store_config_is "${pair%%:*}" general/locale/code "${pair#*:}" || return 1
  done
}

no_install_since() {
  ! grep -q 'setup:install' <<<"$(php_logs_since "$1")"
}

log_has_since() {
  grep -q "$2" <<<"$(php_logs_since "$1")"
}

# Waits until a container stopped, at most the given seconds (180). Prints "<status> <exit code>".
# Without a container id it waits for the php container of the stack.
wait_exit() {
  local id="${1:-}" timeout="${2:-180}" start=$SECONDS
  [ -n "$id" ] || id="$(stack ps -a -q php)"
  while [ "$(docker inspect -f '{{.State.Status}}' "$id")" != exited ] && [ $((SECONDS - start)) -lt "$timeout" ]; do
    sleep 3
  done
  docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' "$id"
}

package_version_is() {
  [ "$(in_php "composer show --format=json $1 | jq -r '.versions[0]'")" = "$2" ]
}

# Logs in to the admin and prints Stores > Configuration. Follows the menu link, because admin URLs carry a secret key.
admin_config_page() {
  local url="$1" jar page key config

  jar="$(mktemp "$SMOKE_TMP/cookies.XXXXXX")"
  page="$(curl -sS -c "$jar" -b "$jar" "$url/admin/")"
  key="$(grep -oE 'name="form_key"[^>]*value="[^"]*"' <<<"$page" | head -1 | sed 's/.*value="//; s/"$//')"
  [ -n "$key" ] || return 1
  page="$(curl -sS -L -c "$jar" -b "$jar" --data-urlencode "form_key=$key" \
    --data-urlencode 'login[username]=admin' --data-urlencode 'login[password]=admin123' "$url/admin/")"
  config="$(grep -oE 'href="[^"]*/admin/system_config/[^"]*"' <<<"$page" | head -1 | sed 's/^href="//; s/"$//')"
  [ -n "$config" ] || return 1
  curl -sS -L -c "$jar" -b "$jar" "$config"
}

# Braintree's system.js needs Prototype.js, which the admin no longer loads, and breaks the JS of every config page.
config_page_without_braintree() {
  local page
  page="$(admin_config_page "$1")" || return 1
  grep -q 'id="config-edit-form"' <<<"$page" && ! grep -q 'PayPal_Braintree/js/system' <<<"$page"
}
