# MyParcel Docker Images

Docker images we use in our open source projects. All images have `linux/amd64` and `linux/arm64` variants.

## Usage

To build the images using the provided root `docker-compose.yml`, first create `.env`:

```bash
cp .env.template .env
```

You can change the variables in the `.env` file to change which versions of the images are built.

After that, use Docker compose to build the images:

```bash
docker compose build
```

This builds all images, also `magento`, which takes many minutes and some GB. To build one image, give its service name, for example `docker compose build wordpress`.

## Contents

## php-xd

[View on GitHub Container Registry 📦](https://ghcr.io/myparcelnl/php-xd)

PHP images on Ubuntu 24.04 with php-fpm and php-cli from [packages.sury.org](https://packages.sury.org/php/README.txt) (Ondřej Surý), Composer 2 and pcov installed, and XDebug enabled. Use them for both CLI and web applications. `php-fpm` listens on port 9000.

Every image uses the same base, so switching PHP versions only means switching the tag: `ghcr.io/myparcelnl/php-xd:<version>`.

The images are rebuilt every week. PHP versions that are end of life (7.4, 8.0, 8.1) only get the security fixes that packages.sury.org backports.

The `wordpress` images in this repo follow every successful `php-xd` build through a `workflow_run` trigger in their workflow; a new image that builds on `php-xd` needs the same trigger. Every Monday `cleanup-ghcr.yml` deletes the untagged versions and the tags no workflow builds anymore from the `php-xd` and `wordpress` packages. For `magento` it deletes run tags, branch tags, old build caches and untagged versions; the tag of a Magento version that left `versions.json` stays. Images built outside this repo (for example in `docker-shopware` and `pdk`) only pick up a new `php-xd` when you build them with `docker compose build --pull`.

Before October 2026 the images were Alpine based. The `<version>-alpine<alpine version>`, `<version>-fpm-alpine` and `<version>-cli-alpine` tags are not rebuilt anymore and do not get security fixes. A Dockerfile that builds on `php-xd` and uses `apk`, `docker-php-ext-install` or `pecl` needs the `apt-get` commands below instead.

### PHP versions

- 7.4 (XDebug 3.1.6)
- 8.0 (latest XDebug 3)
- 8.1 (latest XDebug 3)
- 8.2 (latest XDebug 3)
- 8.3 (latest XDebug 3)
- 8.4 (latest XDebug 3)
- 8.5 (latest XDebug 3)
- 8.6 (latest XDebug 3)

### Adding extensions in a downstream image

Install the package for the extension from packages.sury.org. `PHP_VERSION` and `PHP_INI_DIR` (`/etc/php/<version>`) are set in the image.

```dockerfile
RUN apt-get update && \
    apt-get install -y --no-install-recommends php${PHP_VERSION}-zip && \
    rm -rf /var/lib/apt/lists/*
```

To add PHP settings, put an ini file in `${PHP_INI_DIR}/mods-available` and enable it for cli and fpm with `phpenmod`:

```dockerfile
RUN echo 'memory_limit = 512M' > ${PHP_INI_DIR}/mods-available/memory-limit.ini && \
    phpenmod memory-limit
```

## wordpress

[View on GitHub Container Registry 📦](https://ghcr.io/myparcelnl/wordpress)

WordPress images based on `php-xd`, with pnpm 12 to build the JS of a plugin. The images have no Node.js: pnpm downloads the version from `devEngines.runtime` in the `package.json` of the plugin.

Before November 2026 the `wordpress` images had Node.js and Yarn. Docker keeps using a local image until you pull a new one. After that, a plugin branch that is still on Yarn fails with `ERR_PNPM_OTHER_PM_EXPECTED`. Rebase that branch onto `main`, which brings pnpm. When that is not possible, build the JS with Yarn on your own machine. The weekly cleanup deletes the older images, so you cannot pin one.

> Example: `ghcr.io/myparcelnl/wordpress:6.2.2-php7.4`

### WordPress versions

All versions returned by [the WordPress API](https://api.wordpress.org/core/version-check/1.7/), excluding end-of-life 4.x releases (support floor: 5.2+; CI builds 5.0+).

### PHP versions

- 7.4
- 8.2
- 8.3
- 8.4
- 8.5
- 8.6

## magento

[View on GitHub Container Registry 📦](https://ghcr.io/myparcelnl/magento)

The php container of a Magento Open Source shop with the MyParcel plugin. The image has php-fpm on port 9000, Composer and a Magento that is compiled for production mode. It contains the latest plugin release, the MyParcel seed module and a language pack for each plugin locale. The image has no web server, database or search engine: the test stack in `images/magento/tests/compose.yml` runs it with nginx, MariaDB and OpenSearch. Start it with the image tag and the versions from the table below, and open http://localhost:8808:

```shell
IMAGE=ghcr.io/myparcelnl/magento:2.4.8-php8.3 MARIADB_VERSION=11.8 OPENSEARCH_VERSION=3.10.0 \
  docker compose -f images/magento/tests/compose.yml up -d
```

Give Docker 4 GB of memory or more. MariaDB, OpenSearch and the first install need it.

The shop listens on 127.0.0.1 only, because it has the admin login `admin` / `admin123` and no two-factor authentication. To open it to your network, for example for a phone, set `BIND_ADDRESS=0.0.0.0` and `FULL_URL=http://<address of your computer>:8808`. Magento redirects every other URL to `FULL_URL`.

### Tags

- `ghcr.io/myparcelnl/magento:<magento>-php<php>`, for example `2.4.8-p5-php8.3`.
- `ghcr.io/myparcelnl/magento:<minor>-php<php>`, for example `2.4.8-php8.3`. This tag moves to the new patch release when `versions.json` gets it.
- A run on a branch pushes only `<branch>-<magento>-php<php>`, for example `feat-magento-image-2.4.8-p5-php8.3`. It does not change the two tags above.

`build-magento.yml` builds the images every Monday at 03:00 UTC, at 18:00 UTC on a day with a change in `images/magento` on `main` (`schedule.yml` and `schedule-trigger.yml`), and when you start it manually. Each build installs the latest plugin release. The labels `nl.myparcel.plugin.version` and `nl.myparcel.sdk.version` show the installed versions. Each platform builds on its own runner (`linux/amd64` on `ubuntu-24.04`, `linux/arm64` on `ubuntu-24.04-arm`). A merge job then puts the two platform images in one multi-platform image. When the two platform builds installed different plugin or SDK versions, the merge fails.

After the build, CI checks each image with `tests/smoke.sh check` and starts it with `tests/smoke.sh run`. Only the 2.4.8 pair with PHP 8.3 (`NO_SEED_MINOR` and `NO_SEED_PHP` in `build-magento.yml`) gets the full smoke test, and one more run with `WITH_SEED=0`. The other pairs get `run --quick`: install, seed data, store pages, admin, production mode, disabled modules and one restart. The quick mode skips the entrypoint edge cases (recreate, image update, new `FULL_URL`, unfinished install, developer mode, search timeout) and the plugin modes. Each pair also gets `smoke.sh check` and `run --quick` on an arm64 runner (`ubuntu-24.04-arm`).

On `main`, the build pushes only a run tag (`ci-<run id>-<magento>-php<php>`). The two tags above move to the new image only when all smoke tests of that pair pass. When a smoke test fails, the tags stay on the previous image. The weekly GHCR clean-up removes run tags and untagged images after one day, and branch tags after two weeks.

A manual run can build fewer pairs. Set the input `magento` (a version such as `2.4.8-p5`, or a minor such as `2.4.8`) and/or `php` (such as `8.3`), for example `gh workflow run build-magento.yml --ref <branch> -f magento=2.4.6 -f php=8.2`. Empty inputs build all pairs. The smoke mode of a pair does not change.

The `buildcache-<magento>-php<php>-<arch>` tags are the build cache of CI. Do not use them as images. Only a run on `main` writes them; a run on a branch reads them. The GHCR clean-up removes a cache tag after three weeks without a write, for example when its pair left `versions.json`.

To build an image on your machine, set `MAGENTO_VERSION` and `MAGENTO_PHP_VERSION` in `.env` and run `docker compose build magento`. The Dockerfile reads the accepted advisories of that version from `versions.json`. To build and test it:

```bash
images/magento/tests/smoke.sh build 2.4.8-p5 8.3
images/magento/tests/smoke.sh run 2.4.8-p5 8.3
# Only the checks that depend on the Magento or PHP version
images/magento/tests/smoke.sh run 2.4.8-p5 8.3 --quick
# The image checks of build, for an image that you pulled
images/magento/tests/smoke.sh check 2.4.8-p5 8.3
```

`smoke.sh` loads the helpers and the commands `build`, `check` and `run` from `tests/lib/`, and the scenarios per task from `tests/checks/`; `run --quick` uses only `checks/seed.sh` from that folder. Put a new check in the file of its task.

CI also runs the unit tests of the seed module. On your machine: `composer install --ignore-platform-req='ext-*'` and `vendor/bin/pest` in `images/magento/seed`.

### Versions

`images/magento/versions.json` holds the matrix. CI reads it. MariaDB and OpenSearch are the versions that the shop uses with that Magento version.

| Magento   | PHP      | MariaDB | OpenSearch |
| --------- | -------- | ------- | ---------- |
| 2.4.6-p15 | 8.2      | 10.11   | 3.10.0     |
| 2.4.7-p10 | 8.2, 8.3 | 11.8    | 3.10.0     |
| 2.4.8-p5  | 8.3, 8.4 | 11.8    | 3.10.0     |
| 2.4.9     | 8.4, 8.5 | 12.3    | 3.10.0     |

> [!WARNING]
> Adobe does not support Magento 2.4.6 since 2026-08-11. The image keeps 2.4.6 only because merchants still run it.

`"allow_failure": true` on a version in `versions.json` lets the builds and smoke tests of that version fail without failing the run. Its tags then stay on the previous image.

### Accepted security advisories

Composer does not install a package that has a known security advisory. For each Magento version, `accepted_advisories` in `versions.json` lists the advisory IDs that Composer accepts. A new advisory still stops the build. The Composer audit and `block-insecure` stay on.

| ID                  | Package                 | Severity   | Magento                        | Reason                                                                                                                                             | Accepted   |
| ------------------- | ----------------------- | ---------- | ------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------- | ---------- |
| PKSA-w9tt-7782-78jx | league/flysystem        | low        | 2.4.6-p15, 2.4.7-p10           | Magento 2.4.6 and 2.4.7 require `^2.4`. No 2.x release has the fix.                                                                                | 2026-11-24 |
| PKSA-kbc7-dq62-pt7d | spomky-labs/otphp       | high       | 2.4.6-p15                      | Only `Magento_TwoFactorAuth` uses this package, and the image disables that module. Magento 2.4.6 requires `^10.0`, which has no fix.              | 2026-11-24 |
| PKSA-qv5y-crcz-9nxw | spomky-labs/otphp       | medium     | 2.4.6-p15                      | Same as PKSA-kbc7-dq62-pt7d.                                                                                                                       | 2026-11-24 |
| PKSA-t85t-2sdq-9qvz | spomky-labs/otphp       | none given | 2.4.6-p15                      | Same as PKSA-kbc7-dq62-pt7d.                                                                                                                       | 2026-11-24 |
| PKSA-v91r-5yvq-6fb3 | web-token/jwt-framework | none given | 2.4.6-p15, 2.4.7-p10, 2.4.8-p5 | Magento 2.4.6 to 2.4.8 require `^3.1` or `^3.4`. Only 4.2.10 and later have the fix, but not 4.3.0.                                                | 2026-12-10 |
| PKSA-nw7t-jkd4-nbqj | web-token/jwt-framework | none given | 2.4.6-p15, 2.4.7-p10, 2.4.8-p5 | Magento 2.4.6 to 2.4.8 require `^3.1` or `^3.4`. Only 4.2.9 and later have the fix.                                                                | 2026-12-10 |
| PKSA-f9j7-4qg7-xnh7 | predis/predis           | critical   | 2.4.9                          | Magento 2.4.9 requires `^2.0`. No 2.x release has the fix. Both advisories need a Redis connection, and the image and the test stack use no Redis. | 2026-12-10 |
| PKSA-b567-hr8h-6y87 | predis/predis           | medium     | 2.4.9                          | Same as PKSA-f9j7-4qg7-xnh7.                                                                                                                       | 2026-12-10 |

An advisory that is published after the build does not stop the start of a stack. Before the start installs a plugin or SDK branch or a checkout, it runs `composer audit` on the lock file of the image and logs each advisory it finds as a warning. Composer then ignores these advisories when it resolves the packages, but `composer audit` still reports them. An advisory in a package that is not in the image still stops the start.

### Environment variables

| Variable                                                        | Default                                           | Meaning                                                                                             |
| --------------------------------------------------------------- | ------------------------------------------------- | --------------------------------------------------------------------------------------------------- |
| `BASE_URL`                                                      | `localhost`                                       | Host name, without scheme                                                                           |
| `FULL_URL`                                                      | `https://${BASE_URL}`                             | Base URL that Magento uses. Localhost mode sets `http://`                                           |
| `PLUGIN_VERSION`                                                | (empty)                                           | Composer constraint, for example `dev-INT-1234`. Empty: keep the release from the build             |
| `SDK_VERSION`                                                   | (empty)                                           | Same, for the SDK                                                                                   |
| `PLUGIN_PATH` / `SDK_PATH` / `HYVA_MODULE_PATH`                 | (empty)                                           | Path of a mounted checkout. Empty: the checkout in `plugins/<name>`, if one is mounted              |
| `MAGENTO_MODE`                                                  | `production`                                      | `production` or `developer`                                                                         |
| `ADMIN_USER` / `ADMIN_PASSWORD`                                 | `admin` / `admin123`                              | Admin login that the install creates. The log hides a password that is not the default              |
| `WITH_SEED`                                                     | `1`                                               | Run the seed module on the first install                                                            |
| `SEED_SOURCES`                                                  | `1`                                               | Seed two Benelux sources on the first install. `0`: single-source mode. Other values stop the start |
| `DB_HOST` / `DB_PORT` / `DB_NAME` / `DB_USER` / `DB_PASSWORD`   | `db` / `3306` / `magento` / `magento` / `magento` | Database connection                                                                                 |
| `OPENSEARCH_HOST` / `OPENSEARCH_PORT`                           | `opensearch` / `9200`                             | Search engine                                                                                       |
| `OPENSEARCH_SCHEME` / `OPENSEARCH_USER` / `OPENSEARCH_PASSWORD` | `http` / (empty) / (empty)                        | For a managed OpenSearch with login                                                                 |
| `OPENSEARCH_INDEX_PREFIX`                                       | `magento`                                         | Lets more than one shop use the same OpenSearch                                                     |
| `MAGENTO_CRYPT_KEY`                                             | (empty)                                           | Fixed crypt key. Necessary when the database stays but `app/etc/env.php` does not                   |
| `SMTP_HOST`                                                     | (empty)                                           | Mail goes to `$SMTP_HOST:1025` when you set it. Otherwise Magento discards the mail                 |

### Notes

- The image disables two-factor authentication (`Magento_TwoFactorAuth`, `Magento_AdminAdobeImsTwoFactorAuth`) and all PayPal Braintree modules (`PayPal_Braintree*`). The Braintree admin script needs Prototype.js, which the Magento admin does not load. It stops the JavaScript on every configuration page, also the MyParcel settings.
- When `PLUGIN_VERSION` is empty and the plugin requires one exact SDK version, `SDK_VERSION=dev-main` gets an alias to that version (`dev-main as <version>`). Otherwise, write the alias yourself. A value that already has `as` stays as it is.
- A container does not pull a branch again when it restarts. To get the new commits, remove `/var/www/html/.plugin-modes-applied` and restart the php container.
- A branch can have a higher `setup_version` than the release. To go back to the release after such a branch, remove the volumes with `docker compose down -v`.
- With `WITH_SEED=0` the start disables the seed module. After each image update, the start disables it again and compiles DI again, so that start takes longer.
- The seed creates every product type of Magento Open Source: simple, virtual, downloadable, bundle (fixed and dynamic), configurable (size and colour) and grouped. The fixtures are in `images/magento/seed/fixtures`.
- The seed links nl and be to the stock "Benelux", with the sources Warehouse Amsterdam (priority 1) and Warehouse Antwerpen (priority 2). The website `it` stays on the Default Stock. Some products have stock in only one Benelux source. With `SEED_SOURCES=0` the shop has only the Default Source. To change `SEED_SOURCES` on a seeded shop, remove the volumes with `docker compose down -v`.
- The start uses a checkout at `/var/www/html/plugins/magento`, `/var/www/html/plugins/sdk` or `/var/www/html/plugins/hyva-checkout` when the matching `*_PATH` is empty. It looks for `composer.json`, so an empty folder is not a checkout. A set `*_PATH` wins. A set `PLUGIN_VERSION` or `SDK_VERSION` also wins: the start then does not use that checkout and logs this. `PLUGIN_VERSION` together with `PLUGIN_PATH` stops the start (the same for the SDK).
- Mount a local checkout at `/var/www/html/plugins/<name>`, inside the Magento root. Magento deploys static files relative to its root, so a module outside the root fails. The code sync from the image does not touch `plugins/`.
- `setup:di:compile` loads all PHP files in a local checkout, also its own `vendor/`. Mount a tmpfs over the `vendor/` of the checkout in the php container, for example `tmpfs: [/var/www/html/plugins/magento/vendor]`. If you do not, the start in production mode stops with an error for the plugin and the Hyvä module. The SDK is not a Magento module and does not need it.

## Contributing

Requirements:

- Node.js 24, version 24.21 or later
- pnpm 12, version 12.11 or later
- No Volta on your machine. Its `yarn` does not go through corepack, so the `packageManager` field in `package.json` does not stop it.

Install the dependencies with `pnpm install`.
