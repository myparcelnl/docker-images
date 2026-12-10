#!/usr/bin/env bash
# Smoke tests for the Magento image.
#   smoke.sh build <magento> <php>   Build the image and check its contents.
#   smoke.sh check <magento> <php>   Check the contents of a built image (the checks of build, without the build).
#   smoke.sh run <magento> <php> [--quick]
#                                    Start the built image in tests/compose.yml and check the start sequence.
#                                    --quick: only the checks that depend on the Magento or PHP version (install,
#                                    seed, pages, admin, one restart). It skips the entrypoint edge cases and plugin modes.
#                                    WEB_PORT (8808) sets the web port and BIND_ADDRESS (127.0.0.1) its host address;
#                                    SMOKE_KEEP=1 keeps the stack afterwards.
#                                    PLUGIN_CHECKOUT: plugin checkout for the local checkout check (default: a fresh clone).
#                                    Without vendor/, the smoke runs composer install in it.
#                                    WITH_SEED=0 starts without the seed module and skips the seed and plugin mode checks.
#                                    SEED_SOURCES=0 seeds no extra sources and checks for single-source mode.
#   smoke.sh labels <image>          Print the plugin and SDK version labels of an image, one key=value per line.
set -euo pipefail

IMAGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSIONS_FILE="$IMAGE_DIR/versions.json"
FIXTURES="$IMAGE_DIR/seed/fixtures"
IMAGE_NAME="${IMAGE_NAME:-ghcr.io/myparcelnl/magento}"
TESTS_DIR="$IMAGE_DIR/tests"
# The number of seed orders that the first start creates, read from the start script
SEED_ORDERS="$(grep -o -- '--count=[0-9]*' "$IMAGE_DIR/scripts/_magento.sh" | cut -d= -f2)"

# Shared state of the checks. failures counts the failed checks. The run command sets PROJECT, BASE_ENV, COMPOSE_ENV,
# SMOKE_TMP, SINCE_FIRST_START and FIRST_START_TIME; the stack helpers and the check files read them.
failures=0

# shellcheck source=lib/common.sh
. "$TESTS_DIR/lib/common.sh"
# shellcheck source=lib/image.sh
. "$TESTS_DIR/lib/image.sh"
# shellcheck source=lib/stack.sh
. "$TESTS_DIR/lib/stack.sh"
# shellcheck source=checks/seed.sh
. "$TESTS_DIR/checks/seed.sh"
# shellcheck source=checks/lifecycle.sh
. "$TESTS_DIR/checks/lifecycle.sh"
# shellcheck source=checks/plugin-modes.sh
. "$TESTS_DIR/checks/plugin-modes.sh"
# shellcheck source=lib/run.sh
. "$TESTS_DIR/lib/run.sh"

case "${1:-}" in
  build) shift; cmd_build "$@" ;;
  check) shift; cmd_check "$@" ;;
  run) shift; cmd_run "$@" ;;
  labels) shift; version_labels "${1:?Usage: smoke.sh labels <image>}" ;;
  *) echo "Usage: smoke.sh build|check <magento> <php> | smoke.sh run <magento> <php> [--quick] | smoke.sh labels <image>" >&2; exit 2 ;;
esac
