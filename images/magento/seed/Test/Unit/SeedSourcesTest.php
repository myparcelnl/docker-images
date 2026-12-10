<?php

declare(strict_types=1);

use MyParcelNL\DevSeed\Service\SeedSources;

afterEach(fn () => putenv('SEED_SOURCES'));

it('is on by default and off with SEED_SOURCES=0', function () {
    putenv('SEED_SOURCES');
    expect(SeedSources::enabled())->toBeTrue();

    putenv('SEED_SOURCES=0');
    expect(SeedSources::enabled())->toBeFalse();

    putenv('SEED_SOURCES=1');
    expect(SeedSources::enabled())->toBeTrue();
});
