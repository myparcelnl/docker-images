#!/usr/bin/env bash
# Enables every module except those of disabled-modules.sh. Run in the Magento root as www-data.
set -euo pipefail

php bin/magento module:enable --all
# shellcheck disable=SC2046 # one argument per module
php bin/magento module:disable $("$(dirname "$0")/disabled-modules.sh")
