<?php

declare(strict_types=1);

use MyParcelNL\DevSeed\Service\Fixtures;
use MyParcelNL\DevSeed\Service\ShipmentSource;

/** Picks with the fixture quantities, minus $used (sku => source => qty already shipped). */
function pickSource(string $store, array $items, array $used = []): ?string
{
    $fixtures  = new Fixtures();
    $inventory = $fixtures->inventory();
    $available = fn (string $sku, string $source): float => (float) (
        ($inventory['source_items']['overrides'][$sku][$source] ?? $inventory['source_items']['default_qty'])
        - ($used[$sku][$source] ?? 0)
    );

    return ShipmentSource::pick($inventory, $fixtures->websites(), $store, $items, $available);
}

it('ships a Benelux order from the first source by priority', function () {
    expect(pickSource('nl', [['MP-001', 1]]))->toBe('amsterdam')
        ->and(pickSource('be_fr', [['MP-001', 2]]))->toBe('amsterdam');
});

it('skips a source that does not have every item', function () {
    expect(pickSource('nl', [['MP-008', 1]]))->toBe('antwerpen')
        ->and(pickSource('be_nl', [['MP-001', 1], ['MP-005', 3]]))->toBe('antwerpen');
});

it('picks no source when no source of the stock has every item', function () {
    expect(pickSource('nl', [['MP-006', 1], ['MP-008', 1]]))->toBeNull();
});

it('leaves the source to Magento for a website on the Default Stock', function () {
    expect(pickSource('it', [['MP-001', 1]]))->toBeNull();
});

it('uses the quantity that is in the source now', function () {
    expect(pickSource('nl', [['MP-005', 1]]))->toBe('amsterdam')
        ->and(pickSource('nl', [['MP-005', 1]], ['MP-005' => ['amsterdam' => 2]]))->toBe('antwerpen');
});

it('knows which store views use a seed stock', function () {
    $fixtures = new Fixtures();

    expect(ShipmentSource::usesSeedStock($fixtures->inventory(), $fixtures->websites(), 'nl'))->toBeTrue()
        ->and(ShipmentSource::usesSeedStock($fixtures->inventory(), $fixtures->websites(), 'be_fr'))->toBeTrue()
        ->and(ShipmentSource::usesSeedStock($fixtures->inventory(), $fixtures->websites(), 'it'))->toBeFalse();
});
