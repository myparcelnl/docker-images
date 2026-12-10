<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Service;

/**
 * Picks the source of a seed shipment, as a merchant would in the admin: the first source of the order's stock, by
 * priority, that has every item. Without it, Magento ships an order of a stock with two sources from the Default
 * Source, which is not in that stock. The seed does not ship an order that no single source can ship.
 */
class ShipmentSource
{
    /**
     * @param array<int, array{0: string, 1: int}> $items sku, qty
     * @param callable(string, string): float     $available sku, source code => qty now in that source
     * @return string|null null: a website on the Default Stock (Magento picks), or no single source has every item
     */
    public static function pick(array $inventory, array $websites, string $storeCode, array $items, callable $available): ?string
    {
        foreach (self::stockOf($inventory, $websites, $storeCode)['sources'] ?? [] as $source) {
            $hasAll = true;
            foreach ($items as [$sku, $qty]) {
                $hasAll = $hasAll && $available($sku, $source) >= $qty;
            }
            if ($hasAll) {
                return $source;
            }
        }

        return null;
    }

    /** True when the store view's website is in a stock of inventory.json, false for the Default Stock. */
    public static function usesSeedStock(array $inventory, array $websites, string $storeCode): bool
    {
        return null !== self::stockOf($inventory, $websites, $storeCode);
    }

    /** @return array{name: string, websites: list<string>, sources: list<string>}|null null: the Default Stock */
    /** The stock of inventory.json that the website of $storeCode is on, or null for the Default Stock. */
    public static function stockOf(array $inventory, array $websites, string $storeCode): ?array
    {
        foreach ($websites as $website) {
            if (! in_array($storeCode, array_column($website['stores'], 'code'), true)) {
                continue;
            }
            foreach ($inventory['stocks'] as $stock) {
                if (in_array($website['code'], $stock['websites'], true)) {
                    return $stock;
                }
            }
        }

        return null;
    }
}
