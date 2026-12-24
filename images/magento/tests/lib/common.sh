# shellcheck shell=bash
# Output and shared helpers. Sourced by smoke.sh.

pass() { printf '  PASS  %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; failures=$((failures + 1)); }

# Runs a bash snippet in the image as www-data, without the entrypoint.
in_image() {
  docker run --rm --entrypoint bash --user www-data --workdir /var/www/html "$1" -c "$2"
}

check() {
  local name="$1" image="$2" snippet="$3"

  if in_image "$image" "$snippet" >/dev/null 2>&1; then pass "$name"; else fail "$name"; fi
}

# Stops when versions.json has no entry for this Magento and PHP version.
require_pair() {
  [ "$(matrix_value "$1" ".php | index([\"$2\"]) != null")" = true ] \
    || { echo "Magento $1 with PHP $2 is not in versions.json" >&2; exit 1; }
}

# Stops when no entry of versions.json has this PHP version.
require_php() {
  jq -e --arg php "$1" 'any(.[]; .php | index($php))' "$VERSIONS_FILE" >/dev/null \
    || { echo "PHP $1 is not in versions.json" >&2; exit 1; }
}

# Prints a field of the versions.json entry for a Magento version.
matrix_value() {
  jq -r --arg m "$1" ".[] | select(.magento == \$m) | $2" "$VERSIONS_FILE"
}

expect() {
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then pass "$name"; else fail "$name"; fi
}

finish_run() {
  if [ "$failures" -gt 0 ]; then
    echo "$failures check(s) failed"
    exit 1
  fi
  echo "All checks passed"
}
