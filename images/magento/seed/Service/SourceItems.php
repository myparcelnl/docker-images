<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Service;

/**
 * The source items of fixtures/inventory.json: which SKUs get them, and the qty and status per source.
 */
class SourceItems
{
    /**
     * Every product of products.json and every configurable child. Bundle, configurable and grouped parents take
     * their stock from their items.
     *
     * @return list<string>
     */
    public static function listStockedSkus(array $products, array $configurables): array
    {
        $skus = array_column($products, 'sku');
        foreach ($configurables as $configurable) {
            $skus = array_merge($skus, array_column(ConfigurableChildren::build($configurable), 'sku'));
        }

        return $skus;
    }

    /**
     * @param list<string> $skus
     * @return list<array{sku: string, source: string, qty: int, status: int}>
     */
    /** The qty of $sku in $source: its override in inventory.json, else default_qty. */
    public static function qty(array $inventory, string $sku, string $source): float|int
    {
        return $inventory['source_items']['overrides'][$sku][$source] ?? $inventory['source_items']['default_qty'];
    }

    public static function buildRows(array $inventory, array $skus): array
    {
        $rows = [];
        foreach ($skus as $sku) {
            foreach (array_column($inventory['sources'], 'code') as $source) {
                $qty    = self::qty($inventory, $sku, $source);
                $rows[] = ['sku' => $sku, 'source' => $source, 'qty' => $qty, 'status' => $qty > 0 ? 1 : 0];
            }
        }

        return $rows;
    }
}
