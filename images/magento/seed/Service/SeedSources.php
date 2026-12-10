<?php

declare(strict_types=1);

namespace MyParcelNL\DevSeed\Service;

/**
 * The SEED_SOURCES switch: with 0 the seed creates no sources and stocks, so the shop stays in single-source mode.
 * The entrypoint accepts only 0 or 1. Data patches run once, so the value counts only on the first install.
 */
class SeedSources
{
    public static function enabled(): bool
    {
        return getenv('SEED_SOURCES') !== '0';
    }
}
