# shellcheck shell=bash
# Helpers for the test stack of tests/compose.yml. Sourced by smoke.sh.

# Runs docker compose for the test stack of the current pair. Needs COMPOSE_ENV and PROJECT.
STACK_FILES=()

stack() {
  env "${COMPOSE_ENV[@]}" docker compose -p "$PROJECT" -f "$IMAGE_DIR/tests/compose.yml" ${STACK_FILES[@]+"${STACK_FILES[@]}"} "$@"
}

# Waits until the php container printed the ready line after the given time and php-fpm accepts, or stopped.
wait_ready() {
  local since="$1" timeout="${2:-1200}" start=$SECONDS id

  while [ $((SECONDS - start)) -lt "$timeout" ]; do
    id="$(stack ps -a -q php)"
    if [ -n "$id" ]; then
      # The start prints the ready line just before php-fpm listens: without the port check, nginx can answer 502
      if grep -q 'Magento is ready at ' <<<"$(docker logs --since "$since" "$id" 2>&1)" \
        && docker exec "$id" bash -c 'exec 3<>/dev/tcp/127.0.0.1/9000' 2>/dev/null; then
        return 0
      fi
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

# Prints the HTTP code of a GET of the URL.
http_code() {
  curl -sS -o /dev/null -w '%{http_code}' "$1"
}

http_ok() {
  [ "$(http_code "$1")" = 200 ]
}

# The page gives 200 also when pub/static is empty, so this follows its stylesheet link.
styles_ok() {
  local css

  if ! css="$(curl -fsS --max-time 30 "$1")"; then
    magento_error_report
    return 1
  fi
  css="$(grep -oE 'href="[^"]*/css/styles-m\.css"' <<<"$css" | head -1 | sed 's/^href="//; s/"$//')"
  [ -n "$css" ] && http_ok "$css"
}

# Prints the start of the newest Magento error report and the end of exception.log to stderr. The time of the report
# shows whether it belongs to the failure.
magento_error_report() {
  in_php 'f="$(ls -t var/report/* 2>/dev/null | head -1)"; [ -z "$f" ] || { echo "$f, written $(date -u -r "$f" +%H:%M:%SZ)"; head -c 3000 "$f"; }; echo; tail -c 3000 var/log/exception.log 2>/dev/null' >&2 || true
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

# Fetches a page of the admin with the cookie jar $1 into the file $2. Prints the HTTP code.
admin_get() {
  local jar="$1" file="$2"
  shift 2
  curl -sS -L -c "$jar" -b "$jar" -o "$file" -w '%{http_code}' "$@"
}

# Prints the failed step of admin_config_page, with the HTTP code and the title of the page, to stderr. On an HTTP 500,
# also prints the Magento error report.
admin_step_failed() {
  echo "  admin config page: $1 (HTTP $2, title: $(grep -o '<title>[^<]*' "$3" | head -1 | sed 's/<title>//'))" >&2
  [ "$2" != 500 ] || magento_error_report
}

# Logs in to the admin and prints Stores > Configuration. Follows the menu link, because admin URLs carry a secret key.
admin_config_page() {
  local url="$1" dir jar code key config

  dir="$(mktemp -d "$SMOKE_TMP/admin.XXXXXX")"
  jar="$dir/cookies"
  code="$(admin_get "$jar" "$dir/login.html" "$url/admin/")"
  key="$(grep -oE 'name="form_key"[^>]*value="[^"]*"' "$dir/login.html" | head -1 | sed 's/.*value="//; s/"$//')"
  [ -n "$key" ] || { admin_step_failed "no form_key on the login page" "$code" "$dir/login.html"; return 1; }
  code="$(admin_get "$jar" "$dir/dashboard.html" --data-urlencode "form_key=$key" \
    --data-urlencode 'login[username]=admin' --data-urlencode 'login[password]=admin123' "$url/admin/")"
  config="$(grep -oE 'href="[^"]*/admin/system_config/[^"]*"' "$dir/dashboard.html" | head -1 | sed 's/^href="//; s/"$//')"
  [ -n "$config" ] || { admin_step_failed "no Stores > Configuration link after the login" "$code" "$dir/dashboard.html"; return 1; }
  code="$(admin_get "$jar" "$dir/config.html" "$config")"
  grep -q 'id="config-edit-form"' "$dir/config.html" \
    || { admin_step_failed "no configuration form" "$code" "$dir/config.html"; return 1; }
  cat "$dir/config.html"
}

# Braintree's system.js needs Prototype.js, which the admin no longer loads, and breaks the JS of every config page.
config_page_without_braintree() {
  local page

  page="$(admin_config_page "$1")" || return 1
  ! grep -q 'PayPal_Braintree/js/system' <<<"$page"
}
