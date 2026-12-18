#!/usr/bin/env bash
# Deploys the static content of the Luma and backend themes for the locales of locales.sh. Run in the Magento root as
# www-data.
set -euo pipefail

jobs=4
# Below 2.4.8, a forked deploy job takes over the database config of the parent without the port, and stops
if [ "$(printf '%s\n' 2.4.8 "${MAGENTO_VERSION%%-*}" | sort -V | head -1)" != 2.4.8 ]; then
  jobs=1
fi
# shellcheck disable=SC2046 # one argument per locale
php bin/magento setup:static-content:deploy -f --jobs="$jobs" \
  --theme Magento/luma --theme Magento/backend \
  $("$(dirname "$0")/locales.sh")
