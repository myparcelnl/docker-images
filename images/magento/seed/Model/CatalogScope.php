<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Model;

use Magento\Catalog\Api\CategoryRepositoryInterface;
use Magento\Catalog\Api\Data\CategoryInterfaceFactory;
use Magento\Catalog\Api\ProductRepositoryInterface;
use Magento\Catalog\Model\Product;
use Magento\Catalog\Model\ResourceModel\Category\CollectionFactory as CategoryCollectionFactory;
use Magento\Eav\Model\Config as EavConfig;
use Magento\Framework\App\Area;
use Magento\Framework\App\Config\ScopeConfigInterface;
use Magento\Framework\App\State;
use Magento\Framework\Exception\NoSuchEntityException;
use Magento\Store\Api\GroupRepositoryInterface;
use Magento\Store\Api\WebsiteRepositoryInterface;
use Magento\Store\Model\Store;
use Magento\Store\Model\StoreManagerInterface;
use Magento\Tax\Helper\Data as TaxHelper;
use MyParcelNL\DevSeed\Service\Fixtures;
use Psr\Log\LoggerInterface;

/**
 * What every seed product shares: the admin scope, the seed websites, the seed category, the default attribute set
 * and tax class, the URL key format, the stock, and the attributes that exist. Used by all product patches.
 */
class CatalogScope
{
    public const CATEGORY_NAME = 'MyParcel test products';

    /** The qty of the default source, for every product that has stock. */
    public const STOCK = 1000;

    /** @var array<string, bool> attribute code => exists */
    private array $knownAttributes = [];

    public function __construct(
        private readonly State $appState,
        private readonly StoreManagerInterface $storeManager,
        private readonly WebsiteRepositoryInterface $websiteRepository,
        private readonly GroupRepositoryInterface $groupRepository,
        private readonly ProductRepositoryInterface $productRepository,
        private readonly CategoryInterfaceFactory $categoryFactory,
        private readonly CategoryRepositoryInterface $categoryRepository,
        private readonly CategoryCollectionFactory $categoryCollectionFactory,
        private readonly EavConfig $eavConfig,
        private readonly ScopeConfigInterface $scopeConfig,
        private readonly Fixtures $fixtures,
        private readonly LoggerInterface $logger
    ) {
    }

    public static function urlKey(string $name, string $sku): string
    {
        return trim((string) preg_replace('/[^a-z0-9]+/', '-', strtolower($name . ' ' . $sku)), '-');
    }

    /**
     * @param array<string, mixed>   $attributes code => value
     * @param callable(string): bool $exists
     * @return array<string, mixed>
     */
    public static function filterExistingAttributes(array $attributes, callable $exists): array
    {
        return array_filter($attributes, static fn (string $code): bool => $exists($code), ARRAY_FILTER_USE_KEY);
    }

    /** Runs $callback in the admin area. Attribute values then go to the admin scope (store 0). */
    public function inAdmin(callable $callback): void
    {
        $this->appState->emulateAreaCode(Area::AREA_ADMINHTML, function () use ($callback): void {
            $this->storeManager->setCurrentStore(Store::ADMIN_CODE);
            $callback();
        });
    }

    /** @return list<int> */
    public function websiteIds(): array
    {
        return array_map(
            fn (string $code): int => (int) $this->websiteRepository->get($code)->getId(),
            array_column($this->fixtures->websites(), 'code')
        );
    }

    public function attributeSetId(): int
    {
        return (int) $this->eavConfig->getEntityType(Product::ENTITY)->getDefaultAttributeSetId();
    }

    public function taxClassId(): int
    {
        return (int) $this->scopeConfig->getValue(TaxHelper::CONFIG_DEFAULT_PRODUCT_TAX_CLASS);
    }

    /**
     * Drops a myparcel_* attribute that the installed plugin does not have, with one log line per code, so an older
     * plugin does not fail the seed.
     *
     * @param array<string, mixed> $attributes code => value
     * @return array<string, mixed>
     */
    public function existingAttributes(array $attributes): array
    {
        return self::filterExistingAttributes($attributes, $this->attributeExists(...));
    }

    public function skuExists(string $sku): bool
    {
        try {
            $this->productRepository->get($sku);

            return true;
        } catch (NoSuchEntityException) {
            return false;
        }
    }

    private function attributeExists(string $code): bool
    {
        if (! array_key_exists($code, $this->knownAttributes)) {
            $attribute                    = $this->eavConfig->getAttribute(Product::ENTITY, $code);
            $this->knownAttributes[$code] = $attribute && $attribute->getId();
            if (! $this->knownAttributes[$code]) {
                $this->logger->warning(sprintf('DevSeed: product attribute %s does not exist, products are created without it', $code));
            }
        }

        return $this->knownAttributes[$code];
    }

    /** One category below the root category of the first seed website, shown in the menu. */
    public function categoryId(): int
    {
        $website  = $this->websiteRepository->get($this->fixtures->websites()[0]['code']);
        $parentId = (int) $this->groupRepository->get($website->getDefaultGroupId())->getRootCategoryId();

        $existing = $this->categoryCollectionFactory->create()
            ->addAttributeToFilter('name', self::CATEGORY_NAME)
            ->addAttributeToFilter('parent_id', $parentId)
            ->getFirstItem();
        if ($existing->getId()) {
            return (int) $existing->getId();
        }

        $category = $this->categoryFactory->create();
        $category->setName(self::CATEGORY_NAME)
            ->setParentId($parentId)
            ->setIsActive(true)
            ->setIncludeInMenu(true);
        $category->setData('is_anchor', 1);

        return (int) $this->categoryRepository->save($category)->getId();
    }
}
