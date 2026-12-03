<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Setup\Patch\Data;

use Magento\Framework\Api\SearchCriteriaBuilder;
use Magento\Framework\Exception\NoSuchEntityException;
use Magento\Framework\Setup\Patch\DataPatchInterface;
use Magento\InventoryApi\Api\Data\SourceInterfaceFactory;
use Magento\InventoryApi\Api\Data\StockInterfaceFactory;
use Magento\InventoryApi\Api\Data\StockSourceLinkInterfaceFactory;
use Magento\InventoryApi\Api\SourceRepositoryInterface;
use Magento\InventoryApi\Api\StockRepositoryInterface;
use Magento\InventoryApi\Api\StockSourceLinksSaveInterface;
use Magento\InventorySalesApi\Api\Data\SalesChannelInterface;
use Magento\InventorySalesApi\Api\Data\SalesChannelInterfaceFactory;
use MyParcelNL\DevSeed\Model\Fixtures;

/**
 * Creates the sources and stocks of fixtures/inventory.json. A stock takes its websites from the Default Stock; a
 * website that no stock names stays there. With SEED_SOURCES=0 it does nothing, so the shop stays in single-source
 * mode. Data patches run once: the value counts only on the first install.
 */
class CreateInventory implements DataPatchInterface
{
    public function __construct(
        private readonly Fixtures $fixtures,
        private readonly SourceInterfaceFactory $sourceFactory,
        private readonly SourceRepositoryInterface $sourceRepository,
        private readonly StockInterfaceFactory $stockFactory,
        private readonly StockRepositoryInterface $stockRepository,
        private readonly SalesChannelInterfaceFactory $salesChannelFactory,
        private readonly StockSourceLinkInterfaceFactory $stockSourceLinkFactory,
        private readonly StockSourceLinksSaveInterface $stockSourceLinksSave,
        private readonly SearchCriteriaBuilder $searchCriteriaBuilder
    ) {
    }

    public static function getDependencies(): array
    {
        return [CreateWebsites::class];
    }

    public function getAliases(): array
    {
        return [];
    }

    public static function enabled(): bool
    {
        return getenv('SEED_SOURCES') !== '0';
    }

    public function apply(): self
    {
        if (! self::enabled()) {
            return $this;
        }

        $inventory = $this->fixtures->inventory();
        foreach ($inventory['sources'] as $source) {
            $this->saveSource($source);
        }
        foreach ($inventory['stocks'] as $stock) {
            $this->saveStock($stock);
        }

        return $this;
    }

    private function saveSource(array $fixture): void
    {
        try {
            $this->sourceRepository->get($fixture['code']);

            return;
        } catch (NoSuchEntityException) {
        }

        $source = $this->sourceFactory->create();
        $source->setSourceCode($fixture['code']);
        $source->setName($fixture['name']);
        $source->setEnabled(true);
        $source->setCountryId($fixture['country']);
        $source->setPostcode($fixture['postcode']);
        $source->setCity($fixture['city']);
        $source->setStreet($fixture['street']);
        $source->setUseDefaultCarrierConfig(true);
        $this->sourceRepository->save($source);
    }

    /** Saving the sales channels moves each website from the stock that has it to this stock. */
    private function saveStock(array $fixture): void
    {
        $criteria = $this->searchCriteriaBuilder->addFilter('name', $fixture['name'])->create();
        if ($this->stockRepository->getList($criteria)->getTotalCount() > 0) {
            return;
        }

        $channels = [];
        foreach ($fixture['websites'] as $code) {
            $channel = $this->salesChannelFactory->create();
            $channel->setType(SalesChannelInterface::TYPE_WEBSITE);
            $channel->setCode($code);
            $channels[] = $channel;
        }

        $stock = $this->stockFactory->create();
        $stock->setName($fixture['name']);
        $stock->getExtensionAttributes()->setSalesChannels($channels);
        $stockId = (int) $this->stockRepository->save($stock);

        $links = [];
        foreach ($fixture['sources'] as $index => $sourceCode) {
            $link = $this->stockSourceLinkFactory->create();
            $link->setStockId($stockId);
            $link->setSourceCode($sourceCode);
            $link->setPriority($index + 1);
            $links[] = $link;
        }
        $this->stockSourceLinksSave->execute($links);
    }
}
