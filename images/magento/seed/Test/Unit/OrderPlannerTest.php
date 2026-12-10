<?php

declare(strict_types=1);

use MyParcelNL\DevSeed\Service\DeliveryOptionsFactory;
use MyParcelNL\DevSeed\Service\Fixtures;
use MyParcelNL\DevSeed\Service\OrderPlanner;
use MyParcelNL\DevSeed\Service\ShipmentSource;
use MyParcelNL\DevSeed\Service\SourceItems;

function planner(): OrderPlanner
{
    return new OrderPlanner(new Fixtures(), new DeliveryOptionsFactory(), strtotime('2026-11-24 12:00:00 UTC'));
}

/** @return array<string, string> address id => country */
function addressCountries(): array
{
    return array_column((new Fixtures())->addresses(), 'country', 'id');
}

it('plans the requested number of orders', function () {
    expect(planner()->plan(200))->toHaveCount(200);
});

it('ships about 80 percent with MyParcel', function () {
    $myparcel = array_filter(planner()->plan(200), fn (array $spec) => $spec['shipping'] === 'myparcel');

    expect(count($myparcel))->toBeGreaterThanOrEqual(150)->toBeLessThanOrEqual(170);
});

it('gives delivery options only to MyParcel orders', function () {
    foreach (planner()->plan(200) as $spec) {
        expect($spec['delivery_options'] !== null)->toBe($spec['shipping'] === 'myparcel');
    }
});

it('gives a delivery date only to NL and BE orders', function () {
    $countries = addressCountries();

    foreach (planner()->plan(200) as $spec) {
        if ($spec['delivery_options'] === null) {
            continue;
        }
        $hasDate = in_array($countries[$spec['address_id']], ['NL', 'BE'], true);
        expect(array_key_exists('date', $spec['delivery_options']))->toBe($hasDate);
    }
});

it('plans no pickup orders', function () {
    foreach (planner()->plan(200) as $spec) {
        expect($spec['delivery_options']['isPickup'] ?? false)->toBeFalse()
            ->and($spec['delivery_options']['deliveryType'] ?? null)->not->toBe('pickup');
    }
});

it('spreads orders over websites, countries and payments', function () {
    $plan      = planner()->plan(200);
    $countries = addressCountries();

    $count = fn (array $values) => array_count_values(array_map('strval', $values));

    $stores = $count(array_column($plan, 'store_code'));
    foreach (['nl', 'be_nl', 'be_fr', 'it'] as $store) {
        expect($stores[$store] ?? 0)->toBeGreaterThanOrEqual(5);
    }

    $perCountry = $count(array_map(fn (array $spec) => $countries[$spec['address_id']], $plan));
    foreach (array_unique($countries) as $country) {
        expect($perCountry[$country] ?? 0)->toBeGreaterThanOrEqual(5);
    }

    $payments = $count(array_column($plan, 'payment'));
    foreach (['checkmo', 'banktransfer', 'cashondelivery'] as $payment) {
        expect($payments[$payment] ?? 0)->toBeGreaterThanOrEqual(5);
    }

    $guests = array_filter($plan, fn (array $spec) => $spec['customer_email'] === null);
    expect(count($guests))->toBeGreaterThan(0)->toBeLessThan(200);
});

it('gives customer orders the customer of the store website', function () {
    $emails = ['nl' => 'customer-nl@example.com', 'be_nl' => 'customer-be@example.com',
        'be_fr' => 'customer-be@example.com', 'it' => 'customer-it@example.com'];

    foreach (planner()->plan(200) as $spec) {
        if ($spec['customer_email'] === null) {
            expect($spec['guest']['email'])->toEndWith('@example.com');
            continue;
        }
        expect($spec['customer_email'])->toBe($emails[$spec['store_code']]);
    }
});

it('keeps most orders pending', function () {
    $plan    = planner()->plan(200);
    $pending = array_filter($plan, fn (array $spec) => $spec['status'] === 'pending');

    expect(count($pending) / 200)->toBeGreaterThanOrEqual(0.7);

    foreach ($plan as $spec) {
        expect($spec['status'])->toBeIn(['pending', 'processing', 'complete']);
        if ($spec['status'] === 'complete') {
            expect($spec['shipping'])->not->toBe('myparcel');
        }
    }
});

it('dates orders within the last 30 days', function () {
    $now = strtotime('2026-11-24 12:00:00 UTC');

    foreach (planner()->plan(200) as $spec) {
        $time = strtotime($spec['created_at'] . ' UTC');
        expect($time)->toBeLessThanOrEqual($now)->toBeGreaterThanOrEqual($now - 30 * 86400);
    }
});

it('is deterministic for a seed', function () {
    expect(planner()->plan(200, 1))->toEqual(planner()->plan(200, 1))
        ->and(planner()->plan(200, 1))->not->toEqual(planner()->plan(200, 2));
});

it('only uses options the carrier allows', function () {
    $countries = addressCountries();

    foreach (planner()->plan(200) as $spec) {
        $options = $spec['delivery_options'];
        if ($options === null || $countries[$spec['address_id']] === 'NL') {
            continue;
        }

        expect($options['deliveryType'])->not->toBeIn(['morning', 'evening'])
            ->and($options['packageType'])->not->toBeIn(['mailbox', 'digital_stamp']);
    }
});

it('only plans products that exist', function () {
    $skus = array_column((new Fixtures())->products(), 'sku');

    foreach (planner()->plan(200) as $spec) {
        expect($spec['items'])->not->toBeEmpty();
        foreach ($spec['items'] as [$sku, $qty]) {
            expect($sku)->toBeIn($skus)->and($qty)->toBeGreaterThan(0);
        }
    }
});

it('reaches the free shipping amount for free shipping orders', function () {
    $prices = array_column((new Fixtures())->products(), 'price', 'sku');

    foreach (planner()->plan(200) as $spec) {
        if ($spec['shipping'] !== 'freeshipping') {
            continue;
        }
        $total = array_sum(array_map(fn (array $item) => $prices[$item[0]] * $item[1], $spec['items']));
        expect($total)->toBeGreaterThanOrEqual(100);
    }
});

// Plugin Checkout::getDeliveryData() offers no morning or evening delivery for an age check product
it('never combines age check with morning or evening', function () {
    $ageCheck = array_column(array_filter(
        (new Fixtures())->products(),
        fn (array $product) => ($product['attributes']['myparcel_age_check'] ?? '0') === '1'
    ), 'sku');

    foreach ([2026, 1, 2, 3] as $seed) {
        foreach (planner()->plan(200, $seed) as $spec) {
            if (! in_array($spec['delivery_options']['deliveryType'] ?? null, ['morning', 'evening'], true)) {
                continue;
            }
            expect(array_intersect(array_column($spec['items'], 0), $ageCheck))->toBe([]);
        }
    }
});

it('plans only simple products', function () {
    $simple = array_column(
        array_filter((new Fixtures())->products(), fn (array $p): bool => $p['type'] === 'simple'),
        'sku'
    );

    foreach (planner()->plan(500) as $spec) {
        foreach ($spec['items'] as [$sku]) {
            expect($simple)->toContain($sku);
        }
    }
});

/** The sources that ship the complete orders of $plan, as OrderCreator picks them. */
function shippedSources(array $plan, Fixtures $fixtures): array
{
    $inventory = $fixtures->inventory();
    $used      = [];
    $shipped   = [];
    foreach ($plan as $spec) {
        if ($spec['status'] !== 'complete') {
            continue;
        }
        $available = fn (string $sku, string $source): float => SourceItems::qty($inventory, $sku, $source) - ($used[$sku][$source] ?? 0);
        $source    = ShipmentSource::pick($inventory, $fixtures->websites(), $spec['store_code'], $spec['items'], $available);
        if ($source === null) {
            continue;
        }
        foreach ($spec['items'] as [$sku, $qty]) {
            $used[$sku][$source] = ($used[$sku][$source] ?? 0) + $qty;
        }
        $shipped[$source] = true;
    }

    return array_keys($shipped);
}

it('ships from every source of a seed stock, also with another seed and few orders', function (int $count, int $seed) {
    $shipped = shippedSources(planner()->plan($count, $seed), new Fixtures());

    foreach ((new Fixtures())->inventory()['stocks'] as $stock) {
        expect($shipped)->toContain(...$stock['sources']);
    }
})->with([[200, 2026], [200, 7], [20, 1], [10, 1]]);

it('moves a source order to a store of the stock, with the customer of that website', function () {
    // fixtures in which every order is on the Default Stock website it
    $dir = sys_get_temp_dir() . '/seed-fixtures-' . getmypid();
    @mkdir($dir);
    foreach (glob(__DIR__ . '/../../fixtures/*.json') as $file) {
        copy($file, $dir . '/' . basename($file));
    }
    $websites = json_decode(file_get_contents($dir . '/websites.json'), true);
    foreach ($websites as &$website) {
        foreach ($website['stores'] as &$store) {
            $store['order_weight'] = $website['code'] === 'it' ? 1 : 0;
        }
    }
    unset($website, $store);
    file_put_contents($dir . '/websites.json', json_encode($websites));

    $fixtures  = new Fixtures($dir);
    $plan      = (new OrderPlanner($fixtures, new DeliveryOptionsFactory(), strtotime('2026-11-24 12:00:00 UTC')))->plan(20, 2);
    $customers = array_column($fixtures->customers(), 'email', 'website');
    $moved     = array_values(array_filter($plan, fn (array $spec) => $spec['store_code'] !== 'it'));

    expect($moved)->toHaveCount(2)
        ->and(shippedSources($plan, $fixtures))->toContain('amsterdam', 'antwerpen')
        ->and(array_column($moved, 'customer_email'))->toContain($customers['nl'], null);
    foreach ($moved as $spec) {
        expect($spec['store_code'])->toBe('nl')
            ->and($spec['status'])->toBe('complete')
            ->and($spec['shipping'])->toBe('flatrate')
            ->and($spec['items'])->toHaveCount(1)
            ->and($spec['items'][0][1])->toBe(1)
            ->and($spec['customer_email'])->toBeIn([null, $customers['nl']])
            ->and($spec['guest'] === null)->toBe($spec['customer_email'] !== null);
    }

    array_map('unlink', glob($dir . '/*.json'));
    rmdir($dir);
});
