<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Setup\Patch\Data;

use Magento\Bundle\Api\Data\LinkInterfaceFactory;
use Magento\Bundle\Api\Data\OptionInterfaceFactory;
use Magento\Bundle\Model\Product\Price;
use Magento\Bundle\Model\Product\Type as BundleType;
use Magento\Catalog\Api\CategoryLinkManagementInterface;
use Magento\Catalog\Api\Data\ProductInterfaceFactory;
use Magento\Catalog\Api\ProductRepositoryInterface;
use Magento\Catalog\Model\Product\Attribute\Source\Status;
use Magento\Catalog\Model\Product\Type\AbstractType;
use Magento\Catalog\Model\Product\Visibility;
use Magento\Framework\Setup\Patch\DataPatchInterface;
use MyParcelNL\DevSeed\Model\CatalogScope;
use MyParcelNL\DevSeed\Service\Fixtures;

/**
 * Creates the bundle products of fixtures/bundles.json from simple products. A fixed bundle has its own price and
 * weight; a dynamic one takes them from the chosen items. A SKU that exists already is left as it is.
 */
class CreateBundleProducts implements DataPatchInterface
{
    /** weight_type has no constant; Magento reads it only as true (fixed) or false (dynamic). */
    private const FIXED = ['fixed' => Price::PRICE_TYPE_FIXED, 'dynamic' => Price::PRICE_TYPE_DYNAMIC];

    private const SHIPMENT = ['together' => AbstractType::SHIPMENT_TOGETHER, 'separately' => AbstractType::SHIPMENT_SEPARATELY];

    public function __construct(
        private readonly CatalogScope $scope,
        private readonly OptionInterfaceFactory $optionFactory,
        private readonly LinkInterfaceFactory $linkFactory,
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
            foreach ($this->fixtures->bundles() as $fixture) {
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
            ->setTypeId(BundleType::TYPE_CODE)
            ->setAttributeSetId($this->scope->attributeSetId())
            ->setVisibility(Visibility::VISIBILITY_BOTH)
            ->setStatus(Status::STATUS_ENABLED);
        $product->setWebsiteIds($this->scope->websiteIds())
            ->setTaxClassId($this->scope->taxClassId())
            ->setUrlKey(CatalogScope::urlKey($fixture['name'], $fixture['sku']))
            ->setStockData(['use_config_manage_stock' => 1, 'is_in_stock' => 1])
            ->setData('price_type', self::FIXED[$fixture['price_type']])
            ->setData('weight_type', self::FIXED[$fixture['weight_type']])
            ->setData('sku_type', 0)
            ->setData('price_view', 0)
            ->setData('shipment_type', self::SHIPMENT[$fixture['shipment_type']]);
        if (isset($fixture['price'])) {
            $product->setPrice($fixture['price']);
        }
        if (isset($fixture['weight_grams'])) {
            $product->setWeight($fixture['weight_grams'] / 1000);
        }

        $options = [];
        foreach ($fixture['options'] as $position => $optionFixture) {
            $links = [];
            foreach ($optionFixture['items'] as $index => $item) {
                $links[] = $this->linkFactory->create()
                    ->setSku($item['sku'])
                    ->setQty($item['qty'])
                    ->setIsDefault($optionFixture['required'] && 0 === $index)
                    ->setCanChangeQuantity(0)
                    ->setPosition($index)
                    ->setPrice(0)
                    ->setPriceType(0);
            }
            $options[] = $this->optionFactory->create()
                ->setTitle($optionFixture['title'])
                ->setType($optionFixture['type'])
                ->setRequired($optionFixture['required'])
                ->setPosition($position)
                ->setSku($fixture['sku'])
                ->setProductLinks($links);
        }

        $extension = $product->getExtensionAttributes();
        $extension->setBundleProductOptions($options);
        $product->setExtensionAttributes($extension);

        $this->productRepository->save($product);
        $this->categoryLinkManagement->assignProductToCategories($fixture['sku'], [$this->scope->categoryId()]);
    }
}
