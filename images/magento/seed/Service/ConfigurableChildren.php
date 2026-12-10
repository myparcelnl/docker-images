<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Service;

/**
 * The simple children of a configurable product of fixtures/configurables.json: one per combination of the
 * attribute options, in the order of the attributes and their options. The weight comes from the size.
 */
class ConfigurableChildren
{
    /** @return list<array{sku: string, name: string, values: array<string, string>, weight_grams: int, price: float}> */
    public static function build(array $fixture): array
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
}
