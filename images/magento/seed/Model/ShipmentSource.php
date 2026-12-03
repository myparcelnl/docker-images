<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Model;

/**
 * Picks the source of a seed shipment, as a merchant would in the admin: the first source of the order's stock, by
 * priority, that has every item. Without it, Magento ships an order of a stock with two sources from the Default
 * Source, which is not in that stock.
 */
class ShipmentSource
{
    /**
     * @param array<int, array{0: string, 1: int}> $items sku, qty
     * @param callable(string, string): float     $available sku, source code => qty now in that source
     * @return string|null null: Magento picks (a website on the Default Stock, or no single source has every item)
     */
    public static function pick(array $inventory, array $websites, string $storeCode, array $items, callable $available): ?string
    {
        $websiteCode = null;
        foreach ($websites as $website) {
            if (in_array($storeCode, array_column($website['stores'], 'code'), true)) {
                $websiteCode = $website['code'];
            }
        }

        foreach ($inventory['stocks'] as $stock) {
            if (! in_array($websiteCode, $stock['websites'], true)) {
                continue;
            }
            foreach ($stock['sources'] as $source) {
                $hasAll = true;
                foreach ($items as [$sku, $qty]) {
                    $hasAll = $hasAll && $available($sku, $source) >= $qty;
                }
                if ($hasAll) {
                    return $source;
                }
            }
        }

        return null;
    }
}
