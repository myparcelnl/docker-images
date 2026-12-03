<?php

declare(strict_types=1);

use MyParcelNL\DevSeed\Setup\Patch\Data\CreateInventory;

afterEach(fn () => putenv('SEED_SOURCES'));

it('is on by default and off with SEED_SOURCES=0', function () {
    putenv('SEED_SOURCES');
    expect(CreateInventory::enabled())->toBeTrue();

    putenv('SEED_SOURCES=0');
    expect(CreateInventory::enabled())->toBeFalse();

    putenv('SEED_SOURCES=1');
    expect(CreateInventory::enabled())->toBeTrue();
});
