<?php

declare(strict_types=1);

use MyParcelNL\DevSeed\Service\DeliveryOptionsFactory;
use MyParcelNL\DevSeed\Model\Fixtures;
use MyParcelNL\DevSeed\Model\OrderPlanner;
use MyParcelNL\DevSeed\Setup\Patch\Data\CreateSourceItems;

/** The myparcel_* product attribute codes the installed plugin adds in its UpgradeData. */
function pluginProductAttributeCodes(): array
{
    $source = file_get_contents(__DIR__ . '/../../vendor/myparcelnl/magento/src/Setup/UpgradeData.php');

    preg_match_all('/(?<!removeAttribute\()Product::ENTITY,\s*\'(myparcel_\w+)\'/', $source, $matches);

    $codes = array_values(array_unique($matches[1]));
    sort($codes);

    return $codes;
}

/** Overrides that name a SKU without source items, or a source that does not exist. */
function overrideProblems(Fixtures $fixtures): array
{
    $inventory = $fixtures->inventory();
    $skus      = CreateSourceItems::stockedSkus($fixtures->products(), $fixtures->configurables());
    $sources   = array_column($inventory['sources'], 'code');
    $problems  = [];
    foreach ($inventory['source_items']['overrides'] as $sku => $quantities) {
        if (! in_array($sku, $skus, true)) {
            $problems[] = $sku;
        }
        foreach (array_diff(array_keys($quantities), $sources) as $source) {
            $problems[] = $sku . ':' . $source;
        }
    }

    return $problems;
}

/** The products of products.json without a type, or of type simple. */
function simpleProducts(): array
{
    return array_values(array_filter((new Fixtures())->products(), fn (array $p): bool => $p['type'] === 'simple'));
}

it('gives every simple product a 10-digit HS code and the others none', function () {
    foreach ((new Fixtures())->products() as $product) {
        if ($product['type'] !== 'simple') {
            expect($product)->not->toHaveKey('hs_code')
                ->and($product['attributes'])->not->toHaveKey('myparcel_classification');
            continue;
        }
        expect($product['hs_code'])->toMatch('/^\d{10}$/', $product['sku']);
        expect($product['attributes']['myparcel_classification'])->toBe($product['hs_code']);
    }
});

it('names every product as a shop item with its MyParcel settings', function () {
    $products = (new Fixtures())->products();
    $names    = array_column($products, 'name');

    foreach ([
        'Paperback novel 1 kg (age check off)',
        'Craft beer six-pack 1 kg (age check on)',
        'Ballpoint pens 100 g (10 fit in a mailbox)',
        'Sunglasses 100 g (does not fit in a mailbox)',
        'Postcard 20 g (digital stamp)',
        'Folding chair 4.5 kg (large format)',
        'Laptop 2 kg (no parcel lockers)',
    ] as $name) {
        expect($names)->toContain($name);
    }

    foreach (simpleProducts() as $product) {
        expect($product['name'])->toMatch('/^\S.* \d+(\.\d+)? (g|kg) \(.+\)$/')
            ->and($product['description'])->toStartWith('Test product for the MyParcel plugin. ');
    }

    expect(count($products))->toBeBetween(35, 45)
        ->and(count(array_unique(array_column($products, 'sku'))))->toBe(count($products));
});

it('covers every product attribute of the plugin', function () {
    $used = [];
    foreach ((new Fixtures())->products() as $product) {
        $used = array_merge($used, array_keys($product['attributes']));
    }
    $used = array_values(array_unique($used));
    sort($used);

    expect(pluginProductAttributeCodes())->not->toBeEmpty()
        ->and($used)->toBe(pluginProductAttributeCodes());
});

it('has 9 rules in the delivery costs matrix', function () {
    expect(count((new Fixtures())->deliveryCosts()))->toBe(9);
});

it('defines the websites nl, be and it with their store views', function () {
    $websites = (new Fixtures())->websites();

    expect(array_column($websites, 'code'))->toBe(['nl', 'be', 'it'])
        ->and(array_map(fn (array $website) => array_column($website['stores'], 'code'), $websites))
        ->toBe([['nl'], ['be_nl', 'be_fr'], ['it']]);
});

it('only plans orders for store views of the websites fixture', function () {
    $stores = [];
    foreach ((new Fixtures())->websites() as $website) {
        $stores = array_merge($stores, $website['stores']);
    }
    $codes = array_column($stores, 'code');

    expect(array_column($stores, 'order_weight'))->each->toBeGreaterThan(0);

    $planner = new OrderPlanner(new Fixtures(), new DeliveryOptionsFactory(), strtotime('2026-11-24 12:00:00 UTC'));
    foreach ($planner->plan(200) as $spec) {
        expect($spec['store_code'])->toBeIn($codes);
    }
});

it('names the digital products as not shipped', function () {
    $digital = array_values(array_filter((new Fixtures())->products(), fn (array $p): bool => $p['type'] !== 'simple'));

    expect(array_column($digital, 'sku'))->toBe(['MP-040', 'MP-041']);
    foreach ($digital as $product) {
        expect($product['name'])->toMatch('/ \((virtual|download), not shipped\)$/')
            ->and($product['weight_grams'])->toBe(0)
            ->and($product['description'])->toStartWith('Test product for the MyParcel plugin. ');
    }
});

it('links the e-book to a file of the module', function () {
    $ebook = array_values(array_filter((new Fixtures())->products(), fn (array $p): bool => 'MP-041' === $p['sku']))[0];

    expect($ebook['type'])->toBe('downloadable')
        ->and(is_file(__DIR__ . '/../../files/' . $ebook['link']['file']))->toBeTrue();
});

it('builds the composites from simple products', function () {
    $fixtures = new Fixtures();
    $simple   = array_column(simpleProducts(), 'sku');

    foreach ($fixtures->bundles() as $bundle) {
        expect($bundle['options'])->not->toBeEmpty();
        foreach ($bundle['options'] as $option) {
            expect(array_values(array_diff(array_column($option['items'], 'sku'), $simple)))->toBe([], $bundle['sku']);
        }
    }
    foreach ($fixtures->grouped() as $grouped) {
        expect(array_values(array_diff(array_column($grouped['items'], 'sku'), $simple)))->toBe([], $grouped['sku']);
    }
    foreach (array_merge($fixtures->bundles(), $fixtures->configurables(), $fixtures->grouped()) as $product) {
        expect($product['description'])->toStartWith('Test product for the MyParcel plugin. ');
    }
});

it('gives every simple product stock in a Benelux source', function () {
    $fixtures  = new Fixtures();
    $inventory = $fixtures->inventory();
    $sources   = array_column($inventory['sources'], 'code');
    $websites  = array_column($fixtures->websites(), 'code');

    foreach ($inventory['stocks'] as $stock) {
        expect(array_values(array_diff($stock['websites'], $websites)))->toBe([])
            ->and($stock['sources'])->toBe($sources);
    }
    expect(overrideProblems($fixtures))->toBe([]);
    foreach (simpleProducts() as $product) {
        $quantities = array_map(
            fn (string $source): int => $inventory['source_items']['overrides'][$product['sku']][$source] ?? $inventory['source_items']['default_qty'],
            $sources
        );
        expect(max($quantities))->toBeGreaterThan(0, $product['sku']);
    }
});

it('uses unique SKUs over all fixtures', function () {
    $fixtures = new Fixtures();
    $skus     = array_merge(
        array_column($fixtures->products(), 'sku'),
        array_column($fixtures->bundles(), 'sku'),
        array_column($fixtures->configurables(), 'sku'),
        array_column($fixtures->grouped(), 'sku'),
    );

    expect(count(array_unique($skus)))->toBe(count($skus));
});

it('accepts an override for a configurable child and rejects an unknown SKU or source', function () {
    $dir = sys_get_temp_dir() . '/devseed-fixtures-' . getmypid();
    @mkdir($dir);
    foreach (glob(__DIR__ . '/../../fixtures/*.json') as $file) {
        copy($file, $dir . '/' . basename($file));
    }
    $inventory = json_decode(file_get_contents($dir . '/inventory.json'), true);
    $inventory['source_items']['overrides'] = [
        'MP-C01-S-BLACK' => ['amsterdam' => 0],
        'MP-C01'         => ['amsterdam' => 0],
        'MP-001'         => ['rotterdam' => 5],
    ];
    file_put_contents($dir . '/inventory.json', json_encode($inventory));

    expect(overrideProblems(new Fixtures($dir)))->toBe(['MP-C01', 'MP-001:rotterdam']);

    array_map('unlink', glob($dir . '/*.json'));
    rmdir($dir);
});

it('gives every product of products.json a type', function () {
    foreach ((new Fixtures())->products() as $product) {
        expect($product)->toHaveKey('type')
            ->and($product['type'])->toBeIn(['simple', 'virtual', 'downloadable'], $product['sku']);
    }
});
