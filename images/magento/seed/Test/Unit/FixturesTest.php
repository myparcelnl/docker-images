<?php

declare(strict_types=1);

use MyParcelNL\DevSeed\Model\DeliveryOptionsFactory;
use MyParcelNL\DevSeed\Model\Fixtures;
use MyParcelNL\DevSeed\Model\OrderPlanner;

/** The myparcel_* product attribute codes the installed plugin adds in its UpgradeData. */
function pluginProductAttributeCodes(): array
{
    $source = file_get_contents(__DIR__ . '/../../vendor/myparcelnl/magento/src/Setup/UpgradeData.php');

    preg_match_all('/(?<!removeAttribute\()Product::ENTITY,\s*\'(myparcel_\w+)\'/', $source, $matches);

    $codes = array_values(array_unique($matches[1]));
    sort($codes);

    return $codes;
}

it('gives every product a 10-digit HS code', function () {
    foreach ((new Fixtures())->products() as $product) {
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

    foreach ($products as $product) {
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
