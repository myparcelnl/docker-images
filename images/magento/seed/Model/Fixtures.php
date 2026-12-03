<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Model;

/**
 * Reads the JSON fixtures of the seed (websites, products, composite products, inventory, addresses, customers,
 * delivery costs matrix).
 * Plain arrays, no Magento dependency, so unit tests run on the host.
 */
class Fixtures
{
    private string $dir;

    // No __DIR__ default: compiled DI would keep the path of the build
    public function __construct(?string $dir = null)
    {
        $this->dir = $dir ?? __DIR__ . '/../fixtures';
    }

    /**
     * The first website is the default of the install; the first store view is the default of its website.
     * A store view locale is set only where it differs from its website.
     *
     * @return array<int, array{code: string, name: string, country: string, locale: string, vat: float,
     *     stores: array<int, array{code: string, name: string, locale?: string, order_weight: int}>}>
     */
    public function websites(): array
    {
        return $this->load('websites');
    }

    /**
     * No type means simple. Only simple products have an HS code; a downloadable product has a link to a file in files/.
     *
     * @return array<int, array{sku: string, type?: 'simple'|'virtual'|'downloadable', name: string, description: string,
     *     weight_grams: int, price: float, hs_code?: string, attributes: array<string, mixed>,
     *     link?: array{title: string, file: string}}>
     */
    public function products(): array
    {
        return $this->load('products');
    }

    /**
     * Price and weight are only set when their type is fixed. Items are simple SKUs of products.json.
     *
     * @return array<int, array{sku: string, name: string, description: string, price_type: 'fixed'|'dynamic',
     *     price?: float, weight_type: 'fixed'|'dynamic', weight_grams?: int, shipment_type: 'together'|'separately',
     *     options: array<int, array{title: string, type: 'select'|'checkbox', required: bool,
     *     items: array<int, array{sku: string, qty: int}>}>}>
     */
    public function bundles(): array
    {
        return $this->load('bundles');
    }

    /**
     * attributes: attribute code => option labels, in child order. weights: size label => grams.
     *
     * @return array<int, array{sku: string, name: string, description: string, price: float,
     *     attributes: array<string, list<string>>, weights: array<string, int>, child_attributes: array<string, mixed>}>
     */
    public function configurables(): array
    {
        return $this->load('configurables');
    }

    /** @return array<int, array{sku: string, name: string, description: string, items: array<int, array{sku: string, qty: int}>}> */
    public function grouped(): array
    {
        return $this->load('grouped');
    }

    /**
     * Sources in priority order. A source item gets default_qty unless the override of its SKU names the source.
     *
     * @return array{sources: array<int, array{code: string, name: string, country: string, postcode: string,
     *     city: string, street: string}>, stocks: array<int, array{name: string, websites: list<string>,
     *     sources: list<string>}>, source_items: array{default_qty: int, overrides: array<string, array<string, int>>}}
     */
    public function inventory(): array
    {
        return $this->load('inventory');
    }

    /** @return array<int, array<string, mixed>> */
    public function addresses(): array
    {
        return $this->load('addresses');
    }

    /** @return array<int, array<string, mixed>> */
    public function customers(): array
    {
        return $this->load('customers');
    }

    /** @return array<int, array{name: string, price: float|int, conditions: array<int, array{type: string, value: mixed}>}> */
    public function deliveryCosts(): array
    {
        return $this->load('delivery-costs');
    }

    private function load(string $name): array
    {
        $path = sprintf('%s/%s.json', $this->dir, $name);

        if (! is_file($path)) {
            throw new \RuntimeException(sprintf('Fixture file not found: %s', $path));
        }

        return json_decode(file_get_contents($path), true, 512, JSON_THROW_ON_ERROR);
    }
}
