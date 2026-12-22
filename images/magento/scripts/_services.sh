# Waits for MariaDB and OpenSearch.

# The compose healthchecks do the long wait; this covers a stack without them, as the wordpress image does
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

wait_for_opensearch() {
  local start=$SECONDS url="http://$OPENSEARCH_HOST:$OPENSEARCH_PORT"

  log "Waiting for OpenSearch at $url"
  until curl -fsS -o /dev/null --max-time 10 "$url/_cluster/health?wait_for_status=yellow&timeout=5s" 2>/dev/null; do
    if [ $((SECONDS - start)) -ge "$WAIT_TIMEOUT" ]; then
      fail "OpenSearch did not start at $url within $WAIT_TIMEOUT s. Check the host name, and give OpenSearch enough memory (Docker memory limit, OPENSEARCH_JAVA_OPTS)."
    fi
    sleep 2
  done
}
