# Waits for MariaDB. A `docker compose restart` starts php without the healthcheck of db.

WAIT_TIMEOUT=30

wait_for_mariadb() {
  local start=$SECONDS error

  log "Waiting for MariaDB at $DB_HOST:$DB_PORT"
  until error="$(db_query 'SELECT 1' 2>&1 >/dev/null)"; do
    if [ $((SECONDS - start)) -ge "$WAIT_TIMEOUT" ]; then
      fail "MariaDB at $DB_HOST:$DB_PORT did not respond within $WAIT_TIMEOUT s. Last error: $error"
    fi
    sleep 2
  done
}
