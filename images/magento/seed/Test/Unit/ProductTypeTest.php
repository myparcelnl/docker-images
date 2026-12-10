<?php

declare(strict_types=1);

use MyParcelNL\DevSeed\Service\ProductType;

it('refuses a type that products.json does not support', function () {
    ProductType::resolve(['sku' => 'MP-X', 'type' => 'bundle']);
})->throws(\InvalidArgumentException::class, 'MP-X');
