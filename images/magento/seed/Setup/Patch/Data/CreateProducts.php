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
use Magento\Downloadable\Api\Data\LinkInterfaceFactory;
use Magento\Downloadable\Model\Link;
use Magento\Downloadable\Model\Product\Type as DownloadableType;
use Magento\Framework\App\Filesystem\DirectoryList;
use Magento\Framework\File\Uploader;
use Magento\Framework\Filesystem;
use Magento\Framework\Setup\Patch\DataPatchInterface;
use MyParcelNL\DevSeed\Model\CatalogScope;
use MyParcelNL\DevSeed\Model\Fixtures;

/**
 * Creates the simple, virtual and downloadable products of fixtures/products.json in the seed category, in all seed
 * websites, with stock 1000. The e-book link is a file in pub/media, not a URL: a URL needs its domain in env.php,
 * and restore_env_php writes a new env.php without it. The Dockerfile also puts the file in the image, so a new
 * volume gets it. A SKU that exists already is left as it is.
 */
class CreateProducts implements DataPatchInterface
{
    public const STOCK = 1000;

    public function __construct(
        private readonly CatalogScope $scope,
        private readonly ProductInterfaceFactory $productFactory,
        private readonly ProductRepositoryInterface $productRepository,
        private readonly CategoryLinkManagementInterface $categoryLinkManagement,
        private readonly Fixtures $fixtures,
        private readonly LinkInterfaceFactory $linkFactory,
        private readonly Link $linkModel,
        private readonly Filesystem $filesystem
    ) {
    }

    public static function getDependencies(): array
    {
        return [ConfigureDeliveryCosts::class];
    }

    public function getAliases(): array
    {
        return [];
    }

    /** The Magento type id of a products.json entry; no type means simple. */
    public static function typeId(array $fixture): string
    {
        return match ($fixture['type'] ?? 'simple') {
            'simple'       => Type::TYPE_SIMPLE,
            'virtual'      => Type::TYPE_VIRTUAL,
            'downloadable' => DownloadableType::TYPE_DOWNLOADABLE,
            default        => throw new \InvalidArgumentException(sprintf(
                'Product %s has type %s, which products.json does not support',
                $fixture['sku'] ?? '?',
                $fixture['type']
            )),
        };
    }

    public function apply(): self
    {
        $this->scope->inAdmin(fn () => $this->createProducts());

        return $this;
    }

    private function createProducts(): void
    {
        $websiteIds     = $this->scope->websiteIds();
        $categoryId     = $this->scope->categoryId();
        $attributeSetId = $this->scope->attributeSetId();
        $taxClassId     = $this->scope->taxClassId();

        foreach ($this->fixtures->products() as $fixture) {
            if ($this->scope->skuExists($fixture['sku'])) {
                continue;
            }

            $type    = self::typeId($fixture);
            $product = $this->productFactory->create();
            $product->setSku($fixture['sku'])
                ->setName($fixture['name'])
                ->setDescription($fixture['description'])
                ->setShortDescription($fixture['description'])
                ->setTypeId($type)
                ->setAttributeSetId($attributeSetId)
                ->setPrice($fixture['price'])
                ->setVisibility(Visibility::VISIBILITY_BOTH)
                ->setStatus(Status::STATUS_ENABLED);
            $product->setWebsiteIds($websiteIds)
                ->setTaxClassId($taxClassId)
                ->setUrlKey(CatalogScope::urlKey($fixture['name'], $fixture['sku']))
                ->setStockData(['qty' => self::STOCK, 'is_in_stock' => 1, 'use_config_manage_stock' => 1])
                ->setQuantityAndStockStatus(['qty' => self::STOCK, 'is_in_stock' => 1]);

            if (Type::TYPE_SIMPLE === $type) {
                $product->setWeight($fixture['weight_grams'] / 1000);
            }
            if (isset($fixture['link'])) {
                $this->addLink($product, $fixture['link']);
            }

            foreach ($this->scope->existingAttributes($fixture['attributes']) as $code => $value) {
                $product->setData($code, $value);
            }

            $this->productRepository->save($product);
            $this->categoryLinkManagement->assignProductToCategories($fixture['sku'], [$categoryId]);
        }
    }

    /** @param array{title: string, file: string} $fixture */
    private function addLink(Product $product, array $fixture): void
    {
        $path = Uploader::getDispersionPath($fixture['file']) . '/' . $fixture['file'];
        $this->filesystem->getDirectoryWrite(DirectoryList::MEDIA)
            ->writeFile($this->linkModel->getBasePath() . $path, (string) file_get_contents(__DIR__ . '/../../../files/' . $fixture['file']));

        $link = $this->linkFactory->create();
        $link->setTitle($fixture['title'])
            ->setPrice(0)
            ->setLinkType('file')
            ->setLinkFile($path)
            ->setIsShareable(0)
            ->setNumberOfDownloads(0)
            ->setSortOrder(1);

        $product->setData('links_purchased_separately', 0)
            ->setData('links_title', 'Download');
        $product->getExtensionAttributes()->setDownloadableProductLinks([$link]);
    }
}
