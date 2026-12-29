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

This builds all images. To build one image, give its service name, for example `docker compose build wordpress`.

## Contents

## php-xd

[View on GitHub Container Registry 📦](https://ghcr.io/myparcelnl/php-xd)

PHP images on Ubuntu 24.04 with php-fpm and php-cli from [packages.sury.org](https://packages.sury.org/php/README.txt) (Ondřej Surý), Composer 2 and pcov installed, and XDebug enabled. Use them for both CLI and web applications. `php-fpm` listens on port 9000.

Every image uses the same base, so switching PHP versions only means switching the tag: `ghcr.io/myparcelnl/php-xd:<version>`.

The images are rebuilt every week. PHP versions that are end of life (7.4, 8.0, 8.1) only get the security fixes that packages.sury.org backports.

The `wordpress` and `magento` images in this repo follow every successful `php-xd` build through a `workflow_run` trigger in their workflow; a new image that builds on `php-xd` needs the same trigger. Every Monday `cleanup-ghcr.yml` deletes the untagged versions and the tags no workflow builds anymore from the `php-xd` and `wordpress` packages. For `magento` it deletes the untagged versions, and each tag other than `php<php>` two weeks after its last push. Images built outside this repo (for example in `docker-shopware` and `pdk`) only pick up a new `php-xd` when you build them with `docker compose build --pull`.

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

The php container of a Magento Open Source shop: php-fpm on port 9000, Composer and the start scripts. The image has no Magento: the first start installs Magento of `MAGENTO_VERSION` with Composer, with a language pack for each locale of `scripts/build/locales.sh`. Then it installs the MyParcel plugin, and in production mode it compiles and deploys the static content. The image has no web server, database or search engine.

The install of Magento adds about 45 s to the first start, and downloads about 340 MB from the Composer mirror `mirror.mage-os.org` (measured with Magento 2.4.8-p5 and PHP 8.3). A Composer cache volume on `/tmp/.cache/composer` keeps the downloads for the next shop.

### Tags

- `ghcr.io/myparcelnl/magento:php<php>`, for example `php8.3`. One image for each PHP version of `versions.json`.
- A run on a branch pushes only `<branch>-php<php>`, for example `feat-magento-image-php8.3`.

`build-magento.yml` builds the images after each successful `php-xd` build (every Monday), at 18:00 UTC on a day with a change in `images/magento` on `main` (`schedule.yml` and `schedule-trigger.yml`), and when you start it manually. One job per PHP version builds the amd64 image, tests it, and then pushes one multi-platform image for `linux/amd64` and `linux/arm64` (QEMU). The tag moves only when the tests pass.

The tests are `tests/smoke.sh check` and `tests/smoke.sh run --quick` for each Magento version of that PHP version: the install of Magento and the plugin release, store pages, admin, production mode, disabled modules and one restart. Only a manual run with the input `full` also runs the full smoke test for Magento 2.4.8 with PHP 8.3 (`FULL_MINOR` and `FULL_PHP` in `build-magento.yml`). It adds the scenarios in `tests/checks/`: the edge cases of the start and the plugin install. It fails only the job of PHP 8.3: the jobs of the other PHP versions push their image without it.

A manual run with the full smoke test: `gh workflow run build-magento.yml --ref <branch> -f full=true`.

### Differences from the wordpress image

The image follows the `wordpress` image: it builds on `php-xd`, and the start installs the application and the plugin. It differs where Magento needs it:

- Tags per PHP version, not per version pair. The start installs the Magento version of `MAGENTO_VERSION`, so one image serves each Magento version of its PHP version.
- A handwritten `versions.json`, not an API. The Composer metadata of `magento/project-community-edition` has the PHP versions of each Magento version. But each Magento version also needs its own MariaDB and OpenSearch version and its own accepted advisories, and the list keeps 2.4.6, which Adobe no longer supports.
- A smoke test before each tag. The start runs Composer, `setup:install`, the DI compile and the static deploy. A start that fails leaves the developer without a shop, so CI starts each Magento version before the tag moves.
- The database wait stops the start. Like the `wordpress` image, the start waits 30 s for the database, but after that time it stops with an error: Magento cannot start without a database.

### Test the image

To build an image on your machine, set `MAGENTO_PHP_VERSION` in `.env` and run `docker compose build magento`. To build and test it:

```bash
images/magento/tests/smoke.sh build 8.3
images/magento/tests/smoke.sh run 2.4.8-p5 8.3
# Only the checks that depend on the Magento or PHP version
images/magento/tests/smoke.sh run 2.4.8-p5 8.3 --quick
# The image checks of build, for an image that you pulled
images/magento/tests/smoke.sh check 8.3
```

The smoke test runs the image in `images/magento/tests/compose.yml`, with nginx, MariaDB and OpenSearch. To look into a failed check, start that stack yourself: give the image tag, the Magento version and the versions from the table below, and open http://localhost:8808:

```shell
IMAGE=ghcr.io/myparcelnl/magento:php8.3 MAGENTO_VERSION=2.4.8-p5 MARIADB_VERSION=11.8 OPENSEARCH_VERSION=3.10.0 \
  docker compose -f images/magento/tests/compose.yml up -d
```

That stack also installs the extras of the smoke test: the stub package in `tests/fixtures/extra-package`, and a `touch` command as `FIRST_INSTALL_COMMAND`. To leave them out, set `FIRST_INSTALL_COMMAND=` and `EXTRA_PACKAGE_SOURCE` to an empty folder.

Give Docker 4 GB of memory or more. MariaDB, OpenSearch and the first start need it.

The stack is for tests only. It listens on 127.0.0.1, and the shop has the admin login `admin` / `admin123` without two-factor authentication.

### Versions

`images/magento/versions.json` holds the Magento versions, the PHP versions of each, and their accepted advisories. CI reads it, and the start accepts only a `MAGENTO_VERSION` that it has for the PHP version of the image. MariaDB and OpenSearch are the versions that the shop uses with that Magento version.

| Magento   | PHP      | MariaDB | OpenSearch |
| --------- | -------- | ------- | ---------- |
| 2.4.6-p15 | 8.2      | 10.11   | 3.10.0     |
| 2.4.7-p10 | 8.2, 8.3 | 11.8    | 3.10.0     |
| 2.4.8-p5  | 8.3, 8.4 | 11.8    | 3.10.0     |
| 2.4.9     | 8.4, 8.5 | 12.3    | 3.10.0     |

> [!WARNING]
> Adobe does not support Magento 2.4.6 since 2026-08-11. The image keeps 2.4.6 only because merchants still run it.

### Accepted security advisories

Composer does not install a package that has a known security advisory. For each Magento version, `accepted_advisories` in `versions.json` lists the advisory IDs that Composer accepts. The install of Magento writes them in the `composer.json` of the shop. A new advisory does not stop the start: the start logs it as a warning and installs Magento without blocking. In CI, that warning makes the smoke test fail, and the tag stays on the previous image until someone adds the advisory to `versions.json`. The Composer audit and `block-insecure` stay on.

| ID                                                                                   | Package                   | Severity | Magento                        | Reason                                                                                                                                                                                                                                               | Accepted   |
| ------------------------------------------------------------------------------------ | ------------------------- | -------- | ------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------- |
| [PKSA-w9tt-7782-78jx](https://packagist.org/security-advisories/PKSA-w9tt-7782-78jx) | league/flysystem          | low      | 2.4.6-p15, 2.4.7-p10           | Magento 2.4.6 and 2.4.7 require `^2.4`. No 2.x release has the fix.                                                                                                                                                                                  | 2026-11-24 |
| [PKSA-kbc7-dq62-pt7d](https://packagist.org/security-advisories/PKSA-kbc7-dq62-pt7d) | spomky-labs/otphp         | high     | 2.4.6-p15                      | Only `Magento_TwoFactorAuth` uses this package, and the image disables that module. Magento 2.4.6 requires `^10.0`, which has no fix.                                                                                                                | 2026-11-24 |
| [PKSA-qv5y-crcz-9nxw](https://packagist.org/security-advisories/PKSA-qv5y-crcz-9nxw) | spomky-labs/otphp         | medium   | 2.4.6-p15                      | Same as PKSA-kbc7-dq62-pt7d.                                                                                                                                                                                                                         | 2026-11-24 |
| [PKSA-t85t-2sdq-9qvz](https://packagist.org/security-advisories/PKSA-t85t-2sdq-9qvz) | spomky-labs/otphp         | medium   | 2.4.6-p15                      | Same as PKSA-kbc7-dq62-pt7d.                                                                                                                                                                                                                         | 2026-11-24 |
| [PKSA-v91r-5yvq-6fb3](https://packagist.org/security-advisories/PKSA-v91r-5yvq-6fb3) | web-token/jwt-framework   | high     | 2.4.6-p15, 2.4.7-p10, 2.4.8-p5 | Denial of service. Magento 2.4.6 to 2.4.8 require `^3.1` or `^3.4`. Only 4.2.10 and later have the fix, but not 4.3.0. See the tunnel paragraph below the table.                                                                                     | 2026-12-10 |
| [PKSA-nw7t-jkd4-nbqj](https://packagist.org/security-advisories/PKSA-nw7t-jkd4-nbqj) | web-token/jwt-framework   | high     | 2.4.6-p15, 2.4.7-p10, 2.4.8-p5 | Denial of service without the GMP extension, and the image has GMP. Magento 2.4.6 to 2.4.8 require `^3.1` or `^3.4`. Only 4.2.9 and later have the fix.                                                                                              | 2026-12-10 |
| [PKSA-yzqp-9p72-qzk2](https://packagist.org/security-advisories/PKSA-yzqp-9p72-qzk2) | laminas/laminas-diactoros | medium   | 2.4.6-p15                      | Only `magento/magento2-functional-testing-framework` in the `require-dev` of Magento needs this package, and the shop does not load it. The versions of that framework that fit Magento 2.4.6 require `^2.8`, and only 3.9.1 and later have the fix. | 2026-12-18 |
| [PKSA-f9j7-4qg7-xnh7](https://packagist.org/security-advisories/PKSA-f9j7-4qg7-xnh7) | predis/predis             | critical | 2.4.9                          | Magento 2.4.9 requires `^2.0`. No 2.x release has the fix. All predis advisories need a Redis connection, and the image and the test stack use no Redis. Magento uses predis only for a Redis cache without the phpredis extension.                  | 2026-12-10 |
| [PKSA-b567-hr8h-6y87](https://packagist.org/security-advisories/PKSA-b567-hr8h-6y87) | predis/predis             | medium   | 2.4.9                          | Same as PKSA-f9j7-4qg7-xnh7.                                                                                                                                                                                                                         | 2026-12-10 |
| [PKSA-b9nx-czcm-7mvn](https://packagist.org/security-advisories/PKSA-b9nx-czcm-7mvn) | predis/predis             | medium   | 2.4.9                          | Same as PKSA-f9j7-4qg7-xnh7.                                                                                                                                                                                                                         | 2026-12-29 |
| [PKSA-9dc3-9gw5-3ypy](https://packagist.org/security-advisories/PKSA-9dc3-9gw5-3ypy) | predis/predis             | low      | 2.4.9                          | Same as PKSA-f9j7-4qg7-xnh7.                                                                                                                                                                                                                         | 2026-12-29 |
| [PKSA-hqv4-17sz-1xjt](https://packagist.org/security-advisories/PKSA-hqv4-17sz-1xjt) | predis/predis             | medium   | 2.4.9                          | Same as PKSA-f9j7-4qg7-xnh7.                                                                                                                                                                                                                         | 2026-12-29 |

A tunnel, for example for webhooks, makes the shop reachable from the internet. On such a `FULL_URL`, the start needs another admin password (see Notes). For the accepted advisories of `web-token/jwt-framework` and `league/flysystem`, a tunnel changes this:

- PKSA-nw7t-jkd4-nbqj costs CPU only without the GMP extension. The image has GMP.
- PKSA-v91r-5yvq-6fb3 is a denial of service with an encrypted token (JWE) for more than one recipient. Magento reads its web API tokens as signed tokens (JWS). At most, a request keeps php-fpm busy: it gives no access to data.
- PKSA-w9tt-7782-78jx lets a path with malformed UTF-8 pass the path check of Flysystem. Magento uses Flysystem only for remote storage (`Magento_RemoteStorage`, `Magento_AwsS3`), and the image does not configure it.

Close the tunnel when you no longer need it.

An advisory does not stop the plugin install at the start of a shop. When an advisory blocks a package during the plugin install, the start logs it as a warning and runs `composer require` one more time with that advisory ignored. This applies to the packages of Magento and to the packages of the plugin. After the install, the start puts back the Composer config of the Magento install, so a later `composer update` blocks the advisory again.

### Environment variables

| Variable                                                      | Default                                           | Meaning                                                                                                                                                                                                                                                                                                    |
| ------------------------------------------------------------- | ------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `MAGENTO_VERSION`                                             | (none)                                            | Magento version from `versions.json` for the PHP version of the image, for example `2.4.8-p5`, or a minor version such as `2.4.8` for the patch in `versions.json` of the image. The start stops without it, and on a version that `versions.json` does not have, unless that version is already installed |
| `BASE_URL`                                                    | `localhost`                                       | Host name, without scheme                                                                                                                                                                                                                                                                                  |
| `FULL_URL`                                                    | `https://${BASE_URL}`                             | Base URL that Magento uses                                                                                                                                                                                                                                                                                 |
| `PLUGIN_VERSION`                                              | (empty)                                           | Composer constraint, for example `dev-INT-1234`. Empty: the newest release on Packagist                                                                                                                                                                                                                    |
| `SDK_VERSION`                                                 | (empty)                                           | Same, for the SDK. Empty: the version that the plugin requires                                                                                                                                                                                                                                             |
| `PLUGIN_PATH` / `SDK_PATH`                                    | (empty)                                           | Path of a mounted checkout. Empty: the checkout in `plugins/<name>`, if one is mounted                                                                                                                                                                                                                     |
| `MAGENTO_MODE`                                                | `production`                                      | `production` or `developer`                                                                                                                                                                                                                                                                                |
| `ADMIN_USER` / `ADMIN_PASSWORD`                               | `admin` / `admin123`                              | Admin login that the install creates. The log hides a password that is not the default                                                                                                                                                                                                                     |
| `FIRST_INSTALL_COMMAND`                                       | (empty)                                           | A shell command that runs once in the Magento root, after `setup:install`, for example a seed command. When it fails, the start stops                                                                                                                                                                      |
| `DB_HOST` / `DB_PORT` / `DB_NAME` / `DB_USER` / `DB_PASSWORD` | `db` / `3306` / `magento` / `magento` / `magento` | Database connection                                                                                                                                                                                                                                                                                        |
| `OPENSEARCH_HOST` / `OPENSEARCH_PORT`                         | `opensearch` / `9200`                             | Search engine, over http                                                                                                                                                                                                                                                                                   |
| `SMTP_HOST`                                                   | (empty)                                           | Mail goes to `$SMTP_HOST:1025` when you set it. Otherwise Magento discards the mail                                                                                                                                                                                                                        |

### Notes

- The image disables two-factor authentication (`Magento_TwoFactorAuth`, `Magento_AdminAdobeImsTwoFactorAuth`) and all PayPal Braintree modules (`PayPal_Braintree*`). The Braintree admin script needs Prototype.js, which the Magento admin does not load. It stops the JavaScript on every configuration page, also the MyParcel settings.
- The first start installs Magento with the dependency versions of that day. A restart keeps them, also after a new image. To get the fixes of a newer build of the same Magento version, remove the volumes with `docker compose down -v`, or run `composer update` in the php container.
- When `MAGENTO_VERSION` changes, the start installs the new code and keeps the database, `app/etc/env.php`, `pub/media`, `var/` and `plugins/`. `setup:upgrade` updates the database. A lower version fails in `setup:upgrade`: remove the volumes with `docker compose down -v`.
- The start installs the plugin on the first start and after each change of `MAGENTO_VERSION`. Without `PLUGIN_VERSION`, it installs the newest release on Packagist at that moment. A restart keeps the installed version.
- The start deploys the static content for the locales of `scripts/build/locales.sh`. A store view with another locale gets no static files in production mode.
- When the plugin requires one exact SDK version, `SDK_VERSION=dev-main` gets an alias to that version (`dev-main as <version>`). With a plugin branch (`PLUGIN_VERSION`), the start does not know the requirement before the install: write the alias yourself. A value that already has `as` stays as it is.
- A container does not pull a branch again when it restarts. To get the new commits, remove `/var/www/html/.plugin-install-applied` and restart the php container.
- `ADMIN_USER` counts only on the first install. To use another user name, remove the volumes with `docker compose down -v`.
- A `FULL_URL` is local when its host is `localhost`, a loopback address, a private IPv4 address or `*.dev.myparcel.nl`. On a URL that is not local, for example a tunnel, the start stops when `ADMIN_PASSWORD` is the default `admin123`. With another password, the start sets `ADMIN_PASSWORD` on the admin user at each start. An `ADMIN_USER` that is not the user of the install then stops the start.
- A branch can have a higher `setup_version` than the release. To go back to the release after such a branch, remove the volumes with `docker compose down -v`.
- The start installs each folder in `/var/www/html/plugins/extra` that has a `composer.json` as a Composer path package, together with the plugin. Use it for a module that is not on Packagist, for example a seed module. The image does not know these packages: add one or remove one, and the next start installs the plugin again.
- The start uses a checkout at `/var/www/html/plugins/magento` or `/var/www/html/plugins/sdk` when the matching `*_PATH` is empty. It looks for `composer.json`, so an empty folder is not a checkout. A set `*_PATH` wins. A set `PLUGIN_VERSION` or `SDK_VERSION` also wins: the start then does not use that checkout and logs this. `PLUGIN_VERSION` together with `PLUGIN_PATH` stops the start (the same for the SDK).
- Mount a local checkout at `/var/www/html/plugins/<name>`, inside the Magento root. Magento deploys static files relative to its root, so a module outside the root fails. The install of the Magento code does not touch `plugins/`.
- `setup:di:compile` loads all PHP files in a local checkout, also its own `vendor/`. Mount a tmpfs over the `vendor/` of the checkout in the php container, for example `tmpfs: [/var/www/html/plugins/magento/vendor]`. If you do not, the start in production mode stops with an error for the plugin and the packages in `plugins/extra`. The SDK is not a Magento module and does not need it.

## Contributing

Requirements:

- Node.js 24, version 24.21 or later
- pnpm 12, version 12.11 or later
- No Volta on your machine. Its `yarn` does not go through corepack, so the `packageManager` field in `package.json` does not stop it.

Install the dependencies with `pnpm install`.
