<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Service;

use Magento\Catalog\Model\Product\Type;
use Magento\Downloadable\Model\Product\Type as DownloadableType;

/**
 * The Magento type id of a products.json entry. Refuses a type that CreateProducts cannot create.
 */
class ProductType
{
    public static function resolve(array $fixture): string
    {
        return match ($fixture['type']) {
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
}
