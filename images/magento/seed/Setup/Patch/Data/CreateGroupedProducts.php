<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Setup\Patch\Data;

use Magento\Catalog\Api\CategoryLinkManagementInterface;
use Magento\Catalog\Api\Data\ProductInterfaceFactory;
use Magento\Catalog\Api\Data\ProductLinkInterfaceFactory;
use Magento\Catalog\Api\ProductRepositoryInterface;
use Magento\Catalog\Model\Product\Attribute\Source\Status;
use Magento\Catalog\Model\Product\Type;
use Magento\Catalog\Model\Product\Visibility;
use Magento\Framework\Setup\Patch\DataPatchInterface;
use Magento\GroupedProduct\Model\Product\Type\Grouped;
use MyParcelNL\DevSeed\Model\CatalogScope;
use MyParcelNL\DevSeed\Service\Fixtures;

/**
 * Creates the grouped products of fixtures/grouped.json. In the cart a grouped product becomes its simple items, so
 * the order has no parent item for it. A SKU that exists already is left as it is.
 */
class CreateGroupedProducts implements DataPatchInterface
{
    public function __construct(
        private readonly CatalogScope $scope,
        private readonly ProductLinkInterfaceFactory $linkFactory,
        private readonly ProductInterfaceFactory $productFactory,
        private readonly ProductRepositoryInterface $productRepository,
        private readonly CategoryLinkManagementInterface $categoryLinkManagement,
        private readonly Fixtures $fixtures
    ) {
    }

    public static function getDependencies(): array
    {
        return [CreateProducts::class];
    }

    public function getAliases(): array
    {
        return [];
    }

    public function apply(): self
    {
        $this->scope->inAdmin(function (): void {
            foreach ($this->fixtures->grouped() as $fixture) {
                if (! $this->scope->skuExists($fixture['sku'])) {
                    $this->create($fixture);
                }
            }
        });

        return $this;
    }

    private function create(array $fixture): void
    {
        $product = $this->productFactory->create();
        $product->setSku($fixture['sku'])
            ->setName($fixture['name'])
            ->setDescription($fixture['description'])
            ->setShortDescription($fixture['description'])
            ->setTypeId(Grouped::TYPE_CODE)
            ->setAttributeSetId($this->scope->attributeSetId())
            ->setVisibility(Visibility::VISIBILITY_BOTH)
            ->setStatus(Status::STATUS_ENABLED);
        $product->setWebsiteIds($this->scope->websiteIds())
            ->setTaxClassId($this->scope->taxClassId())
            ->setUrlKey(CatalogScope::urlKey($fixture['name'], $fixture['sku']))
            ->setStockData(['use_config_manage_stock' => 1, 'is_in_stock' => 1]);

        $links = [];
        foreach ($fixture['items'] as $position => $item) {
            $link = $this->linkFactory->create()
                ->setSku($fixture['sku'])
                ->setLinkType('associated')
                ->setLinkedProductSku($item['sku'])
                ->setLinkedProductType(Type::TYPE_SIMPLE)
                ->setPosition($position);
            $link->getExtensionAttributes()->setQty($item['qty']);
            $links[] = $link;
        }
        $product->setProductLinks($links);

        $this->productRepository->save($product);
        $this->categoryLinkManagement->assignProductToCategories($fixture['sku'], [$this->scope->categoryId()]);
    }
}
