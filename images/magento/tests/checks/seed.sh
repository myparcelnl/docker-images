# shellcheck shell=bash
# Checks of the seed data, the orders and the admin config page. Sourced by smoke.sh.

matrix_has_rules() {
  [ "$(config_value myparcelnl_magento_general/matrix/delivery_costs | jq length)" = "$1" ]
}

# Gets a customer token through the storefront REST API. Does not print the token.
customer_login_works() {
  local body
  body="$(jq -c '.[0] | {username: .email, password: .password}' "$FIXTURES/customers.json")"
  curl -sS -X POST -H 'Content-Type: application/json' -d "$body" "$1/rest/nl/V1/integration/customer/token" \
    | grep -qE '^"[A-Za-z0-9._-]+"$'
}

# Checks the data that the seed patches of MyParcelNL_DevSeed create.
seed_checks() {
  local url="$1" products customers addresses rules store

  products="$(jq length "$FIXTURES/products.json")"
  customers="$(jq length "$FIXTURES/customers.json")"
  addresses="$(jq length "$FIXTURES/addresses.json")"
  rules="$(jq length "$FIXTURES/delivery-costs.json")"

  expect "website codes are admin nl be it" \
    db_is "SELECT GROUP_CONCAT(code ORDER BY website_id SEPARATOR ' ') FROM store_website" 'admin nl be it'
  expect "store codes are admin nl be_nl be_fr it" \
    db_is "SELECT GROUP_CONCAT(code ORDER BY store_id SEPARATOR ' ') FROM store" 'admin nl be_nl be_fr it'
  for store in nl be_nl be_fr it; do
    expect "GET /$store/ returns 200" http_ok "$url/$store/"
  done
  expect "locale per store is nl_NL nl_NL fr_FR it_IT" store_locales_are nl:nl_NL be_nl:nl_NL be_fr:fr_FR it:it_IT
  expect "$products products, one per SKU" \
    db_is "SELECT COUNT(*), COUNT(DISTINCT sku) FROM catalog_product_entity" "$products	$products"
  expect "every product is in all three websites" \
    db_is "SELECT COUNT(*) FROM (SELECT product_id FROM catalog_product_website GROUP BY product_id HAVING COUNT(*) = 3) p" "$products"
  expect "delivery costs matrix has $rules rules" matrix_has_rules "$rules"
  expect "carriers/freeshipping/active = 1" config_is carriers/freeshipping/active 1
  expect "carriers/freeshipping/free_shipping_subtotal = 100" config_is carriers/freeshipping/free_shipping_subtotal 100
  expect "carriers/freeshipping/tax_including = 1" config_is carriers/freeshipping/tax_including 1
  expect "carriers/myparcel/shipping_cost = 24.95" config_is carriers/myparcel/shipping_cost 24.95
  expect "PostNL mailbox is on" config_is myparcelnl_magento_postnl_settings/mailbox/active 1
  expect "PostNL digital stamp is on" config_is myparcelnl_magento_postnl_settings/digital_stamp/active 1
  expect "no delivery date key in DE, FR, IT and US orders" db_is \
    "SELECT COUNT(*) FROM sales_order o JOIN sales_order_address a ON a.parent_id = o.entity_id AND a.address_type = 'shipping'
     WHERE a.country_id NOT IN ('NL', 'BE') AND o.myparcel_delivery_options LIKE '%\"date\"%'" 0
  expect "$customers customers with $addresses addresses each" db_is \
    "SELECT COUNT(*), (SELECT COUNT(*) FROM (SELECT parent_id FROM customer_address_entity GROUP BY parent_id HAVING COUNT(*) = $addresses) a) FROM customer_entity" \
    "$customers	$customers"
  expect "every BE, IT and US address has a region" \
    db_is "SELECT COUNT(*) FROM customer_address_entity WHERE country_id IN ('BE', 'IT', 'US') AND region_id IS NULL" 0
  expect "storefront login of the first customer works" customer_login_works "$url"
  order_checks
}

# Checks the orders of myparcel:seed:orders.
order_checks() {
  expect "$SEED_ORDERS seed orders" db_is "SELECT COUNT(*) FROM sales_order" "$SEED_ORDERS"
  expect "at least 150 MyParcel orders with delivery options" db_at_least \
    "SELECT COUNT(*) FROM sales_order WHERE shipping_method = 'myparcel_myparcel' AND myparcel_delivery_options LIKE '{%'" 150
  expect "no pickup orders" db_is "SELECT COUNT(*) FROM sales_order WHERE myparcel_delivery_options LIKE '%\"isPickup\":true%'" 0
  expect "no complete MyParcel orders" \
    db_is "SELECT COUNT(*) FROM sales_order WHERE shipping_method = 'myparcel_myparcel' AND state = 'complete'" 0
  expect "orders are pending, processing and complete" db_is \
    "SELECT GROUP_CONCAT(DISTINCT status ORDER BY status SEPARATOR ' ') FROM sales_order" 'complete pending processing'
  expect "order dates are within the last 30 days" db_is \
    "SELECT COUNT(*) FROM sales_order_grid WHERE created_at < UTC_TIMESTAMP() - INTERVAL 30 DAY OR created_at > UTC_TIMESTAMP()" 0
  expect "no order email sent" db_is "SELECT COUNT(*) FROM sales_order WHERE email_sent = 1 OR send_email = 1" 0
  grep -o 'Created [0-9]* seed orders in [0-9]* s' <<<"$(php_logs_since "$SINCE_FIRST_START")" | sed 's/^/  /'
}

# Logs in to the admin and prints Stores > Configuration. Follows the menu link, because admin URLs carry a secret key.
admin_config_page() {
  local url="$1" jar page key config

  jar="$(mktemp "$SMOKE_TMP/cookies.XXXXXX")"
  page="$(curl -sS -c "$jar" -b "$jar" "$url/admin/")"
  key="$(grep -oE 'name="form_key"[^>]*value="[^"]*"' <<<"$page" | head -1 | sed 's/.*value="//; s/"$//')"
  [ -n "$key" ] || return 1
  page="$(curl -sS -L -c "$jar" -b "$jar" --data-urlencode "form_key=$key" \
    --data-urlencode 'login[username]=admin' --data-urlencode 'login[password]=admin123' "$url/admin/")"
  config="$(grep -oE 'href="[^"]*/admin/system_config/[^"]*"' <<<"$page" | head -1 | sed 's/^href="//; s/"$//')"
  [ -n "$config" ] || return 1
  curl -sS -L -c "$jar" -b "$jar" "$config"
}

# Braintree's system.js needs Prototype.js, which the admin no longer loads, and breaks the JS of every config page.
config_page_without_braintree() {
  local page
  page="$(admin_config_page "$1")" || return 1
  grep -q 'id="config-edit-form"' <<<"$page" && ! grep -q 'PayPal_Braintree/js/system' <<<"$page"
}
