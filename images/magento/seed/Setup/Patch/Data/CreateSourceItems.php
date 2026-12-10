<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Setup\Patch\Data;

use Magento\Framework\Setup\Patch\DataPatchInterface;
use Magento\InventoryApi\Api\Data\SourceItemInterfaceFactory;
use Magento\InventoryApi\Api\SourceItemsSaveInterface;
use MyParcelNL\DevSeed\Service\Fixtures;
use MyParcelNL\DevSeed\Service\SeedSources;
use MyParcelNL\DevSeed\Service\SourceItems;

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

    public function apply(): self
    {
        if (! SeedSources::enabled()) {
            return $this;
        }

        $inventory = $this->fixtures->inventory();
        $items = [];
        foreach (SourceItems::buildRows($inventory, SourceItems::listStockedSkus($this->fixtures->products(), $this->fixtures->configurables())) as $row) {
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
