# Shared functions for the start scripts. Sourced by entrypoint.sh, which runs as root in /var/www/html.

log() {
  printf '[entrypoint] %s\n' "$*"
}

fail() {
  printf '[entrypoint] ERROR: %s\n' "$*" >&2
  exit 1
}

as_www() {
  runuser -u www-data -- "$@"
}

# Logs only the command name: the arguments can hold passwords.
magento() {
  log "> bin/magento $1"
  as_www php bin/magento "$@"
}

# The password goes in an option file: with MYSQL_PWD the client warns about a passwordless login.
# --skip-ssl: the 11.x client requires TLS, and MariaDB 10.11 (Magento 2.4.6) has no certificate.
db_query() {
  mariadb --defaults-extra-file=<(printf '[client]\npassword="%s"\n' "$(sed 's/[\\"]/\\&/g' <<<"$DB_PASSWORD")") \
    --skip-ssl --connect-timeout=5 -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" -N -B "$DB_NAME" -e "$1"
}

# A `docker compose restart` starts php without the healthcheck of db.
wait_for_mariadb() {
  local start=$SECONDS error

  log "Waiting for MariaDB at $DB_HOST:$DB_PORT"
  until error="$(db_query 'SELECT 1' 2>&1 >/dev/null)"; do
    [ $((SECONDS - start)) -lt 30 ] || fail "MariaDB at $DB_HOST:$DB_PORT did not respond within 30 s. Last error: $error"
    sleep 2
  done
}

# True when the host of the URL is not on the internet: localhost, a loopback or private IPv4 address, the IPv6
# loopback, or *.dev.myparcel.nl (Traefik on the developer's machine).
is_local_url() {
  local host="${1#*://}"

  [[ "$host" == '[::1]'* ]] && return 0
  host="${host%%[:/]*}"
  host="${host,,}"
  [[ "$host" == localhost || "$host" == *.dev.myparcel.nl ]] && return 0
  # Only an IPv4 literal: a host name such as 10.example.com is on the internet
  [[ $host =~ ^[0-9.]+$ ]] || return 1
  [[ $host =~ ^(127\.|10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.) ]]
}

# Sets a config value on default scope.
set_config() {
  db_query "INSERT INTO core_config_data (scope, scope_id, path, value) VALUES ('default', 0, '${1//\'/\'\'}', '${2//\'/\'\'}')
    ON DUPLICATE KEY UPDATE value = VALUES(value)"
}
