<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Setup\Patch\Data;

use Magento\Framework\Setup\Patch\DataPatchInterface;
use Magento\InventoryApi\Api\Data\SourceItemInterfaceFactory;
use Magento\InventoryApi\Api\SourceItemsSaveInterface;
use MyParcelNL\DevSeed\Model\Fixtures;
use MyParcelNL\DevSeed\Model\SeedSources;

/**
 * Saves the source items of fixtures/inventory.json for every product that has stock. Not part of CreateInventory:
 * the stock save creates the index table inventory_stock_<id>, and a source item save in the same patch transaction
 * then fails with MariaDB error 1412 (table definition has changed).
 */
class CreateSourceItems implements DataPatchInterface
{
    public function __construct(
        private readonly Fixtures $fixtures,
        private readonly SourceItemInterfaceFactory $sourceItemFactory,
        private readonly SourceItemsSaveInterface $sourceItemsSave
    ) {
    }

    public static function getDependencies(): array
    {
        return [CreateInventory::class, CreateProducts::class, CreateConfigurableProducts::class];
    }

    public function getAliases(): array
    {
        return [];
    }

    /**
     * The SKUs that have source items: every product of products.json and every configurable child. Bundle,
     * configurable and grouped parents take their stock from their items.
     *
     * @return list<string>
     */
    public static function stockedSkus(array $products, array $configurables): array
    {
        $skus = array_column($products, 'sku');
        foreach ($configurables as $configurable) {
            $skus = array_merge($skus, array_column(CreateConfigurableProducts::children($configurable), 'sku'));
        }

        return $skus;
    }

    /**
     * @param list<string> $skus
     * @return list<array{sku: string, source: string, qty: int, status: int}>
     */
    public static function sourceItemRows(array $inventory, array $skus): array
    {
        $rows = [];
        foreach ($skus as $sku) {
            foreach (array_column($inventory['sources'], 'code') as $source) {
                $qty    = $inventory['source_items']['overrides'][$sku][$source] ?? $inventory['source_items']['default_qty'];
                $rows[] = ['sku' => $sku, 'source' => $source, 'qty' => $qty, 'status' => $qty > 0 ? 1 : 0];
            }
        }

        return $rows;
    }

    public function apply(): self
    {
        if (! SeedSources::enabled()) {
            return $this;
        }

        $inventory = $this->fixtures->inventory();
        $items = [];
        foreach (self::sourceItemRows($inventory, self::stockedSkus($this->fixtures->products(), $this->fixtures->configurables())) as $row) {
            $item = $this->sourceItemFactory->create();
            $item->setSku($row['sku']);
            $item->setSourceCode($row['source']);
            $item->setQuantity($row['qty']);
            $item->setStatus($row['status']);
            $items[] = $item;
        }
        $this->sourceItemsSave->execute($items);

        return $this;
    }
}
