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

# True when the product page of the store view shows the product as in stock. Not the GraphQL stock_status: with
# MSI, Magento 2.4.8 gives OUT_OF_STOCK for every bundle outside a cart (InventoryGraphQl StockStatusProvider).
in_stock() {
  local request_path page
  request_path="$(db_value "SELECT u.request_path FROM url_rewrite u JOIN store s ON s.store_id = u.store_id
    JOIN catalog_product_entity e ON e.entity_id = u.entity_id
    WHERE u.entity_type = 'product' AND u.metadata IS NULL AND u.redirect_type = 0 AND s.code = '$2' AND e.sku = '$3'")"
  [ -n "$request_path" ] || return 1
  # Not curl | grep -q: grep stops at the match, curl then fails on the closed pipe, and pipefail fails the check
  page="$(curl -sS "$1/$2/$request_path")"
  grep -q 'class="stock available"' <<<"$page"
}

# True when each file link of the shop has its file in pub/media, and there is at least one.
link_files_exist() {
  local files file
  files="$(db_value "SELECT link_file FROM downloadable_link WHERE link_type = 'file'")"
  [ -n "$files" ] || return 1
  for file in $files; do
    in_php "test -s pub/media/downloadable/files/links$file" || return 1
  done
}

# jq: the number of children of a configurable fixture, one per combination of its attribute options.
JQ_CHILDREN='def children: [.attributes[] | length] | reduce .[] as $n (1; . * $n);'

# Number of catalog products of the fixtures: products, bundles, grouped, and per configurable the parent and children.
fixture_product_count() {
  jq -n --slurpfile p "$FIXTURES/products.json" --slurpfile b "$FIXTURES/bundles.json" \
    --slurpfile g "$FIXTURES/grouped.json" --slurpfile c "$FIXTURES/configurables.json" \
    "$JQ_CHILDREN"'($p[0] | length) + ($b[0] | length) + ($g[0] | length) + ([$c[0][] | 1 + children] | add // 0)'
}

# Checks the product types, the composite products and the sources of the seed. All expected values come from the
# fixtures.
catalog_checks() {
  local url="$1" simple types bundles children grouped skus stores store sku
  simple="$(jq -n --slurpfile p "$FIXTURES/products.json" --slurpfile c "$FIXTURES/configurables.json" \
    "$JQ_CHILDREN"'([$p[0][] | select(.type == "simple")] | length) + ([$c[0][] | children] | add // 0)')"
  types="$(jq -rn --slurpfile p "$FIXTURES/products.json" --slurpfile b "$FIXTURES/bundles.json" \
    --slurpfile g "$FIXTURES/grouped.json" --slurpfile c "$FIXTURES/configurables.json" --arg simple "$simple" \
    '[($p[0] | group_by(.type) | map({key: .[0].type, value: length}) | from_entries)
      + {simple: ($simple | tonumber), bundle: ($b[0] | length), grouped: ($g[0] | length), configurable: ($c[0] | length)}
      | to_entries[] | select(.value > 0) | "\(.key):\(.value)"] | sort | join(" ")')"
  bundles="$(jq -r '[.[] | "\(.sku):\(.options | length)"] | sort | join(" ")' "$FIXTURES/bundles.json")"
  children="$(jq -r "$JQ_CHILDREN"'[.[] | "\(.sku):\(children)"] | sort | join(" ")' "$FIXTURES/configurables.json")"
  grouped="$(jq -r '[.[] | "\(.sku):\(.items | length)"] | sort | join(" ")' "$FIXTURES/grouped.json")"

  expect "products per type are $types" db_is \
    "SELECT GROUP_CONCAT(CONCAT(type_id, ':', n) ORDER BY type_id SEPARATOR ' ') FROM (SELECT type_id, COUNT(*) n FROM catalog_product_entity GROUP BY type_id) t" \
    "$types"
  expect "bundle options are $bundles" db_is \
    "SELECT GROUP_CONCAT(CONCAT(e.sku, ':', n) ORDER BY e.sku SEPARATOR ' ') FROM (SELECT parent_id, COUNT(*) n FROM catalog_product_bundle_option GROUP BY parent_id) o JOIN catalog_product_entity e ON e.entity_id = o.parent_id" \
    "$bundles"
  expect "configurable children are $children" db_is \
    "SELECT GROUP_CONCAT(CONCAT(e.sku, ':', n) ORDER BY e.sku SEPARATOR ' ') FROM (SELECT parent_id, COUNT(*) n FROM catalog_product_super_link GROUP BY parent_id) l JOIN catalog_product_entity e ON e.entity_id = l.parent_id" \
    "$children"
  expect "grouped links are $grouped" db_is \
    "SELECT GROUP_CONCAT(CONCAT(e.sku, ':', n) ORDER BY e.sku SEPARATOR ' ') FROM (SELECT l.product_id, COUNT(*) n FROM catalog_product_link l
       JOIN catalog_product_link_type t ON t.link_type_id = l.link_type_id WHERE t.code = 'super' GROUP BY l.product_id) g JOIN catalog_product_entity e ON e.entity_id = g.product_id" \
    "$grouped"
  expect "every downloadable link file exists" link_files_exist
  if [ "${SEED_SOURCES:-1}" != 0 ]; then
    source_checks
  else
    expect "only the default source (SEED_SOURCES=0)" \
      db_is "SELECT GROUP_CONCAT(source_code SEPARATOR ' ') FROM inventory_source" 'default'
  fi
  # The composites and the non-simple products, in the first store view of each website
  skus="$(jq -rn --slurpfile p "$FIXTURES/products.json" --slurpfile b "$FIXTURES/bundles.json" \
    --slurpfile g "$FIXTURES/grouped.json" --slurpfile c "$FIXTURES/configurables.json" \
    '[($b[0], $c[0], $g[0])[].sku, ($p[0][] | select(.type != "simple") | .sku)] | join(" ")')"
  stores="$(jq -r '[.[].stores[0].code] | join(" ")' "$FIXTURES/websites.json")"
  for store in $stores; do
    for sku in $skus; do
      expect "$sku is in stock in $store" in_stock "$url" "$store" "$sku"
    done
  done
}

# Checks the sources, stocks, source items and shipment sources of fixtures/inventory.json.
source_checks() {
  local sources links items shipped websites
  sources="$(jq -r '[.sources[].code, "default"] | sort | join(" ")' "$FIXTURES/inventory.json")"
  links="$(jq -rn --slurpfile i "$FIXTURES/inventory.json" --slurpfile w "$FIXTURES/websites.json" \
    '[$w[0][].code as $c | "\($c):\(first($i[0].stocks[] | select(.websites | index($c)) | .name) // "Default Stock")"] | sort | join(" ")')"
  # Only the overrides with qty 0: the seed orders can ship from the others and lower their qty
  items="$(jq -r '[.source_items.overrides | to_entries[] | .key as $sku | .value | to_entries[] | select(.value == 0)
    | "\($sku):\(.key):0:0"] | sort | join(" ")' "$FIXTURES/inventory.json")"
  # Each source of a seed stock ships, and a website outside a seed stock ships from the default source
  shipped="$(jq -rn --slurpfile i "$FIXTURES/inventory.json" --slurpfile w "$FIXTURES/websites.json" \
    '[($i[0].stocks[] | .name as $n | .sources[] | "\($n):\(.)"),
      ($w[0][].code | select(IN($i[0].stocks[].websites[]) | not) | "Default Stock:default")] | unique | join(" ")')"
  websites="$(jq -r '[.[].code] | sort | join(" ")' "$FIXTURES/websites.json")"

  expect "sources are $sources" \
    db_is "SELECT GROUP_CONCAT(source_code ORDER BY source_code SEPARATOR ' ') FROM inventory_source" "$sources"
  expect "stock links are $links" db_is \
    "SELECT GROUP_CONCAT(CONCAT(c.code, ':', s.name) ORDER BY c.code SEPARATOR ' ') FROM inventory_stock_sales_channel c JOIN inventory_stock s ON s.stock_id = c.stock_id" \
    "$links"
  expect "the out-of-stock overrides are $items" db_is \
    "SELECT GROUP_CONCAT(CONCAT(i.sku, ':', i.source_code, ':', CAST(i.quantity AS UNSIGNED), ':', i.status) ORDER BY CONCAT(i.sku, ':', i.source_code) SEPARATOR ' ')
     FROM inventory_source_item i WHERE CONCAT(i.sku, ':', i.source_code) IN ($(jq -r '[.source_items.overrides | to_entries[] | .key as $sku | .value | to_entries[] | select(.value == 0) | "'\''\($sku):\(.key)'\''"] | join(",")' "$FIXTURES/inventory.json"))" \
    "$items"
  expect "the shipments come from $shipped" db_is \
    "SELECT GROUP_CONCAT(DISTINCT CONCAT(s.name, ':', iss.source_code) ORDER BY CONCAT(s.name, ':', iss.source_code) SEPARATOR ' ')
     FROM inventory_shipment_source iss JOIN sales_shipment sh ON sh.entity_id = iss.shipment_id
     JOIN store st ON st.store_id = sh.store_id JOIN store_website w ON w.website_id = st.website_id
     JOIN inventory_stock_sales_channel c ON c.type = 'website' AND c.code = w.code JOIN inventory_stock s ON s.stock_id = c.stock_id" \
    "$shipped"
  expect "the websites $websites have shipments" db_is \
    "SELECT GROUP_CONCAT(DISTINCT w.code ORDER BY w.code SEPARATOR ' ') FROM sales_shipment sh
     JOIN store st ON st.store_id = sh.store_id JOIN store_website w ON w.website_id = st.website_id" \
    "$websites"
}

# Checks the data that the seed patches of MyParcelNL_DevSeed create.
seed_checks() {
  local url="$1" products customers addresses rules store

  products="$(fixture_product_count)"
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
  # The products have weights in kg (general/locale/weight_unit = kgs); the plugin must read them as kilo
  expect "the plugin reads the weights as kilo" config_is myparcelnl_magento_general/print/weight_indication kilo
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
  catalog_checks "$url"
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
