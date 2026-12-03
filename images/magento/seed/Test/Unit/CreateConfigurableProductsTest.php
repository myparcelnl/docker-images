<?php

declare(strict_types=1);

use MyParcelNL\DevSeed\Model\Fixtures;
use MyParcelNL\DevSeed\Setup\Patch\Data\CreateConfigurableProducts;

it('makes one child per size and colour', function () {
    $children = CreateConfigurableProducts::children((new Fixtures())->configurables()[0]);

    expect(array_column($children, 'sku'))->toBe([
        'MP-C01-S-BLACK', 'MP-C01-S-WHITE', 'MP-C01-M-BLACK', 'MP-C01-M-WHITE', 'MP-C01-L-BLACK', 'MP-C01-L-WHITE',
    ])
        ->and($children[0]['values'])->toBe(['size' => 'S', 'color' => 'Black'])
        ->and($children[0]['weight_grams'])->toBe(150)
        ->and($children[5]['weight_grams'])->toBe(250)
        ->and($children[0]['price'])->toBe(19.95)
        ->and($children[0]['name'])->toBe('T-shirt in sizes and colours S Black 150 g');
});
