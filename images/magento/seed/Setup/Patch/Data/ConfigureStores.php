<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Setup\Patch\Data;

use Magento\Directory\Helper\Data as DirectoryHelper;
use Magento\Framework\App\Config\Storage\WriterInterface;
use Magento\Framework\Setup\Patch\DataPatchInterface;
use Magento\Shipping\Model\Config as ShippingConfig;
use Magento\Store\Api\StoreRepositoryInterface;
use Magento\Store\Api\WebsiteRepositoryInterface;
use Magento\Store\Model\ScopeInterface;
use Magento\Tax\Api\Data\TaxRateInterfaceFactory;
use Magento\Tax\Api\Data\TaxRuleInterfaceFactory;
use Magento\Tax\Api\TaxRateRepositoryInterface;
use Magento\Tax\Api\TaxRuleRepositoryInterface;
use Magento\Tax\Model\Calculation\RateFactory;
use Magento\Tax\Model\ClassModel;
use Magento\Tax\Model\Config as TaxConfig;
use Magento\Tax\Model\ResourceModel\Calculation\Rule\CollectionFactory as TaxRuleCollectionFactory;
use Magento\Tax\Model\ResourceModel\TaxClass\CollectionFactory as TaxClassCollectionFactory;
use MyParcelNL\DevSeed\Service\Fixtures;
use MyParcelNL\Magento\Service\Config;

/**
 * Sets the store config: country, locale and tax per website, and shipping, payment and MyParcel
 * values on default scope, also the PostNL mailbox and digital stamp that the seed orders use.
 * Prices include tax (rates from websites.json) and cross-border trade is on, so a product has
 * the same price in each country.
 */
class ConfigureStores implements DataPatchInterface
{
    public const TAX_RULE_CODE = 'VAT NL BE IT';

    private const DEFAULT_CONFIG = [
        DirectoryHelper::XML_PATH_DEFAULT_COUNTRY             => 'NL',
        DirectoryHelper::XML_PATH_WEIGHT_UNIT                 => 'kgs',
        ShippingConfig::XML_PATH_ORIGIN_COUNTRY_ID            => 'NL',
        TaxConfig::CONFIG_XML_PATH_PRICE_INCLUDES_TAX         => '1',
        TaxConfig::CONFIG_XML_PATH_SHIPPING_INCLUDES_TAX      => '1',
        TaxConfig::CONFIG_XML_PATH_CROSS_BORDER_TRADE_ENABLED => '1',
        TaxConfig::CONFIG_XML_PATH_DEFAULT_COUNTRY            => 'NL',
        TaxConfig::CONFIG_XML_PATH_PRICE_DISPLAY_TYPE         => '2',
        TaxConfig::CONFIG_XML_PATH_DISPLAY_SHIPPING           => '2',
        TaxConfig::XML_PATH_DISPLAY_CART_PRICE                => '2',
        TaxConfig::XML_PATH_DISPLAY_CART_SUBTOTAL             => '2',
        TaxConfig::XML_PATH_DISPLAY_CART_SHIPPING             => '2',
        TaxConfig::XML_PATH_DISPLAY_SALES_PRICE               => '2',
        TaxConfig::XML_PATH_DISPLAY_SALES_SUBTOTAL            => '2',
        TaxConfig::XML_PATH_DISPLAY_SALES_SHIPPING            => '2',
        'carriers/flatrate/active'                            => '1',
        'carriers/freeshipping/active'                        => '1',
        'carriers/freeshipping/free_shipping_subtotal'        => '100',
        'carriers/freeshipping/tax_including'                 => '1',
        'payment/checkmo/active'                              => '1',
        'payment/banktransfer/active'                         => '1',
        'payment/cashondelivery/active'                       => '1',
        Config::XML_PATH_MAGENTO_CARRIER . 'shipping_cost'    => '24.95',
        // The product weights are in kg (XML_PATH_WEIGHT_UNIT); without this the plugin reads 2.2 kg as 2 g
        Config::XML_PATH_GENERAL . 'print/weight_indication' => 'kilo',
        // The seed orders use these package types, so the checkout must offer them too
        Config::XML_PATH_POSTNL_SETTINGS . 'mailbox/active'       => '1',
        Config::XML_PATH_POSTNL_SETTINGS . 'digital_stamp/active' => '1',
    ];

    public function __construct(
        private readonly WriterInterface $configWriter,
        private readonly WebsiteRepositoryInterface $websiteRepository,
        private readonly StoreRepositoryInterface $storeRepository,
        private readonly RateFactory $rateFactory,
        private readonly TaxRateInterfaceFactory $taxRateFactory,
        private readonly TaxRateRepositoryInterface $taxRateRepository,
        private readonly TaxRuleInterfaceFactory $taxRuleFactory,
        private readonly TaxRuleRepositoryInterface $taxRuleRepository,
        private readonly TaxRuleCollectionFactory $taxRuleCollectionFactory,
        private readonly TaxClassCollectionFactory $taxClassCollectionFactory,
        private readonly Fixtures $fixtures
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

    public function apply(): self
    {
        foreach (self::DEFAULT_CONFIG as $path => $value) {
            $this->configWriter->save($path, $value);
        }

        $websites = $this->fixtures->websites();

        foreach ($websites as $website) {
            $websiteId = (int) $this->websiteRepository->get($website['code'])->getId();
            $this->saveForWebsite(DirectoryHelper::XML_PATH_DEFAULT_COUNTRY, $website['country'], $websiteId);
            $this->saveForWebsite(DirectoryHelper::XML_PATH_DEFAULT_LOCALE, $website['locale'], $websiteId);
            $this->saveForWebsite(TaxConfig::CONFIG_XML_PATH_DEFAULT_COUNTRY, $website['country'], $websiteId);

            foreach ($website['stores'] as $store) {
                if (! isset($store['locale'])) {
                    continue;
                }
                $storeId = (int) $this->storeRepository->get($store['code'])->getId();
                $this->configWriter->save(
                    DirectoryHelper::XML_PATH_DEFAULT_LOCALE,
                    $store['locale'],
                    ScopeInterface::SCOPE_STORES,
                    $storeId
                );
            }
        }

        $this->createTaxRule($websites);

        return $this;
    }

    private function saveForWebsite(string $path, string $value, int $websiteId): void
    {
        $this->configWriter->save($path, $value, ScopeInterface::SCOPE_WEBSITES, $websiteId);
    }

    /** @param array<int, array{country: string, vat: float}> $websites */
    private function createTaxRule(array $websites): void
    {
        $rateIds = [];
        foreach ($websites as $website) {
            $rateIds[] = $this->taxRateId($website['country'], (float) $website['vat']);
        }

        $existing = $this->taxRuleCollectionFactory->create()->addFieldToFilter('code', self::TAX_RULE_CODE);
        if ($existing->getSize()) {
            return;
        }

        $rule = $this->taxRuleFactory->create();
        $rule->setCode(self::TAX_RULE_CODE)
            ->setPriority(0)
            ->setPosition(0)
            ->setCustomerTaxClassIds([$this->taxClassId('Retail Customer', ClassModel::TAX_CLASS_TYPE_CUSTOMER)])
            ->setProductTaxClassIds([$this->taxClassId('Taxable Goods', ClassModel::TAX_CLASS_TYPE_PRODUCT)])
            ->setTaxRateIds(array_values(array_unique($rateIds)));
        $this->taxRuleRepository->save($rule);
    }

    private function taxRateId(string $country, float $rate): int
    {
        $code = 'VAT ' . $country;

        $existing = $this->rateFactory->create()->loadByCode($code);
        if ($existing->getId()) {
            return (int) $existing->getId();
        }

        $taxRate = $this->taxRateFactory->create();
        $taxRate->setCode($code)
            ->setTaxCountryId($country)
            ->setTaxRegionId(0)
            ->setTaxPostcode('*')
            ->setRate($rate);

        return (int) $this->taxRateRepository->save($taxRate)->getId();
    }

    /** Tax classes that setup:install creates. */
    private function taxClassId(string $name, string $type): int
    {
        $id = (int) $this->taxClassCollectionFactory->create()
            ->addFieldToFilter('class_name', $name)
            ->addFieldToFilter('class_type', $type)
            ->getFirstItem()
            ->getId();

        if (! $id) {
            throw new \RuntimeException(sprintf('Tax class "%s" (%s) does not exist', $name, $type));
        }

        return $id;
    }
}
