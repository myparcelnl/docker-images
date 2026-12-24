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

# True when the host of the URL is not on the internet: localhost, a loopback or private IPv4 address, the IPv6
# loopback, or *.dev.myparcel.nl (Traefik on the developer's machine).
is_local_url() {
  local host="${1#*://}"

  case "$host" in
    '[::1]'*) return 0 ;;
  esac
  host="${host%%[:/]*}"
  host="${host,,}"
  case "$host" in
    localhost | *.dev.myparcel.nl) return 0 ;;
  esac
  # Only an IPv4 literal: a host name such as 10.example.com is on the internet
  [[ $host =~ ^[0-9.]+$ ]] || return 1
  case "$host" in
    127.* | 10.* | 192.168.* | 172.1[6-9].* | 172.2[0-9].* | 172.3[01].*) return 0 ;;
  esac
  return 1
}

sql_quote() {
  printf "'%s'" "${1//\'/\'\'}"
}

CONFIG_CHANGED=0

# Sets a config value on default scope. Sets CONFIG_CHANGED=1 when the value changed.
set_config() {
  local path value current
  path="$(sql_quote "$1")"
  value="$(sql_quote "$2")"
  current="$(db_query "SELECT value FROM core_config_data WHERE scope = 'default' AND scope_id = 0 AND path = $path")"

  if [ "$current" != "$2" ]; then
    db_query "INSERT INTO core_config_data (scope, scope_id, path, value) VALUES ('default', 0, $path, $value)
      ON DUPLICATE KEY UPDATE value = VALUES(value)"
    CONFIG_CHANGED=1
  fi
}

# Prints the advisory IDs in the output of a failed Composer command, separated by spaces.
# Reads the quoted list of Composer's message: a repository other than Packagist can use any ID format.
blocked_advisories() {
  grep -oE 'security advisories \([^)]*\)' "$1" | grep -oE '"[^"]+"' | tr -d '"' | sort -u | paste -sd ' ' - || true
}
