#!/usr/bin/env bash
# Smoke tests for the Magento image.
#   smoke.sh build <php>             Build the image of a PHP version and check its contents.
#   smoke.sh check <php>             Check the contents of a built image (the checks of build, without the build).
#   smoke.sh run <magento> <php> [--quick]
#                                    Start the image of the PHP version with MAGENTO_VERSION=<magento> in
#                                    tests/compose.yml and check the start sequence.
#                                    --quick: only the checks that depend on the Magento or PHP version (install of
#                                    Magento and the plugin release, pages, admin, one restart). It skips the
#                                    entrypoint edge cases and the plugin install checks.
#                                    WEB_PORT (8808) sets the web port and BIND_ADDRESS (127.0.0.1) its host address;
#                                    SMOKE_KEEP=1 keeps the stack afterwards.
#                                    PLUGIN_CHECKOUT: plugin checkout for the local checkout check (default: the commit of the installed release).
#                                    Without vendor/autoload.php, the smoke runs composer install in it.
set -euo pipefail

IMAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSIONS_FILE="$IMAGE_DIR/versions.json"
IMAGE_NAME="${IMAGE_NAME:-ghcr.io/myparcelnl/magento}"
TESTS_DIR="$IMAGE_DIR/tests"

# Shared state of the checks. failures counts the failed checks. The run command sets PROJECT, BASE_ENV, COMPOSE_ENV,
# SMOKE_TMP, SINCE_FIRST_START and FIRST_START_TIME; the stack helpers and the check files read them.
failures=0

# shellcheck source=lib/common.sh
. "$TESTS_DIR/lib/common.sh"
# shellcheck source=lib/image.sh
. "$TESTS_DIR/lib/image.sh"
# shellcheck source=lib/stack.sh
. "$TESTS_DIR/lib/stack.sh"
# shellcheck source=checks/lifecycle.sh
. "$TESTS_DIR/checks/lifecycle.sh"
# shellcheck source=checks/plugin-install.sh
. "$TESTS_DIR/checks/plugin-install.sh"
# shellcheck source=lib/run.sh
. "$TESTS_DIR/lib/run.sh"

case "${1:-}" in
  build) shift; cmd_build "$@" ;;
  check) shift; cmd_check "$@" ;;
  run) shift; cmd_run "$@" ;;
  *) echo "Usage: smoke.sh build|check <php> | smoke.sh run <magento> <php> [--quick]" >&2; exit 2 ;;
esac
