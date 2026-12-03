<?php

declare(strict_types=1);

use MyParcelNL\DevSeed\Setup\Patch\Data\CreateProducts;

it('maps the fixture type to the Magento type', function () {
    expect(CreateProducts::typeId(['sku' => 'MP-001']))->toBe('simple')
        ->and(CreateProducts::typeId(['type' => 'virtual']))->toBe('virtual')
        ->and(CreateProducts::typeId(['type' => 'downloadable']))->toBe('downloadable');
});

it('refuses a type that products.json does not support', function () {
    CreateProducts::typeId(['sku' => 'MP-X', 'type' => 'bundle']);
})->throws(\InvalidArgumentException::class, 'MP-X');

it('puts the e-book file in the dispersion folder of Magento', function () {
    expect(CreateProducts::linkFilePath('ebook-sample.pdf'))->toBe('/e/b/ebook-sample.pdf');
});
