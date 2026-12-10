<?php

declare(strict_types=1);

use MyParcelNL\DevSeed\Service\Fixtures;
use MyParcelNL\DevSeed\Service\SourceItems;

it('stocks the products and the configurable children', function () {
    $fixtures = new Fixtures();
    $skus     = SourceItems::listStockedSkus($fixtures->products(), $fixtures->configurables());

    expect($skus)->toContain('MP-001', 'MP-040', 'MP-041', 'MP-C01-S-BLACK', 'MP-C01-L-WHITE')
        ->not->toContain('MP-C01')
        ->and(count($skus))->toBe(count($fixtures->products()) + 6);
});

it('applies the overrides per source', function () {
    $rows = SourceItems::buildRows((new Fixtures())->inventory(), ['MP-006', 'MP-008', 'MP-001']);

    expect($rows)->toBe([
        ['sku' => 'MP-006', 'source' => 'amsterdam', 'qty' => 1000, 'status' => 1],
        ['sku' => 'MP-006', 'source' => 'antwerpen', 'qty' => 0, 'status' => 0],
        ['sku' => 'MP-008', 'source' => 'amsterdam', 'qty' => 0, 'status' => 0],
        ['sku' => 'MP-008', 'source' => 'antwerpen', 'qty' => 1000, 'status' => 1],
        ['sku' => 'MP-001', 'source' => 'amsterdam', 'qty' => 1000, 'status' => 1],
        ['sku' => 'MP-001', 'source' => 'antwerpen', 'qty' => 1000, 'status' => 1],
    ]);
});
