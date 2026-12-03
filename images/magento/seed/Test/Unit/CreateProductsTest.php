<?php

declare(strict_types=1);

use MyParcelNL\DevSeed\Setup\Patch\Data\CreateProducts;

it('refuses a type that products.json does not support', function () {
    CreateProducts::typeId(['sku' => 'MP-X', 'type' => 'bundle']);
})->throws(\InvalidArgumentException::class, 'MP-X');
