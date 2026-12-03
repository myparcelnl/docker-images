<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Setup\Patch\Data;

use Magento\Catalog\Api\CategoryLinkManagementInterface;
use Magento\Catalog\Api\Data\ProductInterfaceFactory;
use Magento\Catalog\Api\ProductRepositoryInterface;
use Magento\Catalog\Model\Product;
use Magento\Catalog\Model\Product\Attribute\Source\Status;
use Magento\Catalog\Model\Product\Type;
use Magento\Catalog\Model\Product\Visibility;
use Magento\ConfigurableProduct\Helper\Product\Options\Factory as ConfigurableOptionsFactory;
use Magento\ConfigurableProduct\Model\Product\Type\Configurable;
use Magento\Eav\Api\AttributeOptionManagementInterface;
use Magento\Eav\Api\Data\AttributeOptionInterfaceFactory;
use Magento\Eav\Model\Config as EavConfig;
use Magento\Eav\Model\Entity\Attribute\ScopedAttributeInterface;
use Magento\Eav\Setup\EavSetupFactory;
use Magento\Framework\Setup\ModuleDataSetupInterface;
use Magento\Framework\Setup\Patch\DataPatchInterface;
use MyParcelNL\DevSeed\Model\CatalogScope;
use MyParcelNL\DevSeed\Model\Fixtures;

/**
 * Creates the configurable products of fixtures/configurables.json: one simple child per combination of the
 * attribute options, each with its own weight. Creates the size attribute; color is in a default Magento install.
 * Both must be global dropdowns, or Magento does not offer them for a configurable product.
 */
class CreateConfigurableProducts implements DataPatchInterface
{
    public function __construct(
        private readonly CatalogScope $scope,
        private readonly ModuleDataSetupInterface $moduleDataSetup,
        private readonly EavSetupFactory $eavSetupFactory,
        private readonly EavConfig $eavConfig,
        private readonly AttributeOptionManagementInterface $optionManagement,
        private readonly AttributeOptionInterfaceFactory $optionFactory,
        private readonly ConfigurableOptionsFactory $configurableOptionsFactory,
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

    /**
     * One child per combination, in the order of the attributes and their options. The weight comes from the size.
     *
     * @return list<array{sku: string, name: string, values: array<string, string>, weight_grams: int, price: float}>
     */
    public static function children(array $fixture): array
    {
        $combinations = [[]];
        foreach ($fixture['attributes'] as $code => $labels) {
            $next = [];
            foreach ($combinations as $combination) {
                foreach ($labels as $label) {
                    $next[] = $combination + [$code => $label];
                }
            }
            $combinations = $next;
        }

        $baseName = trim((string) preg_replace('/\s*\(.*\)$/', '', $fixture['name']));
        $children = [];
        foreach ($combinations as $values) {
            $weight     = $fixture['weights'][$values['size']];
            $children[] = [
                'sku'          => strtoupper($fixture['sku'] . '-' . implode('-', $values)),
                'name'         => sprintf('%s %s %d g', $baseName, implode(' ', $values), $weight),
                'values'       => $values,
                'weight_grams' => $weight,
                'price'        => $fixture['price'],
            ];
        }

        return $children;
    }

    public function apply(): self
    {
        $this->scope->inAdmin(function (): void {
            foreach ($this->fixtures->configurables() as $fixture) {
                if (! $this->scope->skuExists($fixture['sku'])) {
                    $this->create($fixture);
                }
            }
        });

        return $this;
    }

    private function create(array $fixture): void
    {
        $optionIds = [];
        foreach ($fixture['attributes'] as $code => $labels) {
            $optionIds[$code] = $this->attributeOptions($code, $labels);
        }

        $websiteIds     = $this->scope->websiteIds();
        $attributeSetId = $this->scope->attributeSetId();
        $taxClassId     = $this->scope->taxClassId();

        $childIds = [];
        foreach (self::children($fixture) as $child) {
            $product = $this->productFactory->create();
            $product->setSku($child['sku'])
                ->setName($child['name'])
                ->setTypeId(Type::TYPE_SIMPLE)
                ->setAttributeSetId($attributeSetId)
                ->setPrice($child['price'])
                ->setWeight($child['weight_grams'] / 1000)
                ->setVisibility(Visibility::VISIBILITY_NOT_VISIBLE)
                ->setStatus(Status::STATUS_ENABLED);
            $product->setWebsiteIds($websiteIds)
                ->setTaxClassId($taxClassId)
                ->setUrlKey(CatalogScope::urlKey($child['name'], $child['sku']))
                ->setStockData(['qty' => CreateProducts::STOCK, 'is_in_stock' => 1, 'use_config_manage_stock' => 1])
                ->setQuantityAndStockStatus(['qty' => CreateProducts::STOCK, 'is_in_stock' => 1]);
            foreach ($child['values'] as $code => $label) {
                $product->setData($code, $optionIds[$code][$label]);
            }
            foreach ($this->scope->existingAttributes($fixture['child_attributes']) as $code => $value) {
                $product->setData($code, $value);
            }
            $childIds[] = (int) $this->productRepository->save($product)->getId();
        }

        $configurableData = [];
        $position         = 0;
        foreach ($fixture['attributes'] as $code => $labels) {
            $attribute          = $this->eavConfig->getAttribute(Product::ENTITY, $code);
            $configurableData[] = [
                'attribute_id' => (int) $attribute->getId(),
                'code'         => $code,
                'label'        => $attribute->getDefaultFrontendLabel(),
                'position'     => $position++,
                'values'       => array_map(fn (string $label): array => ['value_index' => $optionIds[$code][$label]], $labels),
            ];
        }

        $parent = $this->productFactory->create();
        $parent->setSku($fixture['sku'])
            ->setName($fixture['name'])
            ->setDescription($fixture['description'])
            ->setShortDescription($fixture['description'])
            ->setTypeId(Configurable::TYPE_CODE)
            ->setAttributeSetId($attributeSetId)
            ->setPrice($fixture['price'])
            ->setVisibility(Visibility::VISIBILITY_BOTH)
            ->setStatus(Status::STATUS_ENABLED);
        $parent->setWebsiteIds($websiteIds)
            ->setTaxClassId($taxClassId)
            ->setUrlKey(CatalogScope::urlKey($fixture['name'], $fixture['sku']))
            ->setStockData(['use_config_manage_stock' => 1, 'is_in_stock' => 1]);
        $extension = $parent->getExtensionAttributes();
        $extension->setConfigurableProductOptions($this->configurableOptionsFactory->create($configurableData));
        $extension->setConfigurableProductLinks($childIds);
        $parent->setExtensionAttributes($extension);

        $this->productRepository->save($parent);
        $this->categoryLinkManagement->assignProductToCategories($fixture['sku'], [$this->scope->categoryId()]);
    }

    /**
     * Creates the attribute when it is missing, puts it in the default attribute set, and adds the missing labels.
     *
     * @param list<string> $labels
     * @return array<string, int> label => option id
     */
    private function attributeOptions(string $code, array $labels): array
    {
        $eavSetup = $this->eavSetupFactory->create(['setup' => $this->moduleDataSetup]);
        if (! $eavSetup->getAttributeId(Product::ENTITY, $code)) {
            $eavSetup->addAttribute(Product::ENTITY, $code, [
                'type'                    => 'int',
                'input'                   => 'select',
                'label'                   => ucfirst($code),
                'global'                  => ScopedAttributeInterface::SCOPE_GLOBAL,
                'required'                => false,
                'user_defined'            => true,
                'visible_on_front'        => true,
                'used_in_product_listing' => true,
                'apply_to'                => '',
            ]);
        }
        $eavSetup->addAttributeToSet(Product::ENTITY, $this->scope->attributeSetId(), 'General', $code);
        $this->eavConfig->clear();

        $existing = $this->optionIds($code);
        foreach (array_diff($labels, array_keys($existing)) as $label) {
            $this->optionManagement->add(Product::ENTITY, $code, $this->optionFactory->create()->setLabel($label));
        }

        return $this->optionIds($code);
    }

    /** @return array<string, int> label => option id */
    private function optionIds(string $code): array
    {
        $ids = [];
        foreach ($this->optionManagement->getItems(Product::ENTITY, $code) as $option) {
            if ('' !== (string) $option->getValue()) {
                $ids[(string) $option->getLabel()] = (int) $option->getValue();
            }
        }

        return $ids;
    }
}
