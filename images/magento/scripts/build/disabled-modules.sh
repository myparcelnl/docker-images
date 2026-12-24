#!/usr/bin/env bash
# Prints the modules the image disables, one per line. Run it in the Magento root.
# Two-factor authentication, and every PayPal Braintree module: their admin script needs Prototype.js and stops the
# JavaScript on every configuration page.
set -euo pipefail

printf '%s\n' Magento_TwoFactorAuth Magento_AdminAdobeImsTwoFactorAuth
status="$(bin/magento module:status)"
grep -E '^PayPal_Braintree[A-Za-z]*$' <<<"$status" | sort -u || true
