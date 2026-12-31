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

This builds the images of the root `docker-compose.yml`. To build one image, give its service name, for example `docker compose build wordpress`.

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

The php container of a Magento Open Source shop for development: php-fpm on port 9000, Composer and the start scripts. The image has no Magento: the first start installs Magento of `MAGENTO_VERSION` with Composer, with the language packs `fr_FR`, `it_IT` and `nl_NL`. Then it installs the MyParcel plugin, and runs Magento in developer mode. The image has no web server, database or search engine: run nginx, MariaDB and OpenSearch in their own containers.

The install of Magento adds about 45 s to the first start, and downloads about 340 MB from the Composer mirror `mirror.mage-os.org` (measured with Magento 2.4.8-p5 and PHP 8.3). A Composer cache volume on `/tmp/.cache/composer` keeps the downloads for the next shop.

### Tags

- `ghcr.io/myparcelnl/magento:php<php>`, for example `php8.3`. One image for each PHP version of `versions.json`.
- A run on a branch pushes only `<branch>-php<php>`, for example `feat-magento-image-php8.3`.

`build-magento.yml` builds the images after each successful `php-xd` build (every Monday), at 18:00 UTC on a day with a change in `images/magento` on `main` (`schedule.yml` and `schedule-trigger.yml`), and when you start it manually. One job per PHP version builds and pushes one multi-platform image for `linux/amd64` and `linux/arm64`.

To build an image on your machine: `docker build --build-arg PHP_VERSION=8.3 -t ghcr.io/myparcelnl/magento:php8.3 images/magento`.

### Differences from the wordpress image

The image follows the `wordpress` image: it builds on `php-xd`, the start installs the application and the plugin, and the start is the check. It differs where Magento needs it:

- Tags per PHP version, not per version pair. The start installs the Magento version of `MAGENTO_VERSION`, so one image serves each Magento version of its PHP version.
- A handwritten `versions.json`, not an API. The Composer metadata of `magento/product-community-edition` has the PHP versions of each Magento version. But each Magento version also needs its own MariaDB and OpenSearch version, and the list keeps 2.4.6, which Adobe no longer supports.
- The start stops on each failed step, and writes `/tmp/magento-ready` only at the end. The compose file that runs the image adds a healthcheck on that file, and the web container waits for it, because the volume has no code before the first install.
- The database wait stops the start. Like the `wordpress` image, the start waits 30 s for the database, but after that time it stops with an error: Magento cannot start without a database.

### Versions

`images/magento/versions.json` holds the Magento versions and the PHP versions of each. CI reads it, and the start accepts only a `MAGENTO_VERSION` that it has for the PHP version of the image, or the installed version. MariaDB and OpenSearch are the versions that the shop uses with that Magento version.

> [!WARNING]
> Adobe does not support Magento 2.4.6 since 2026-08-11. The image keeps 2.4.6 only because merchants still run it.

### Environment variables

| Variable                                                      | Default                                           | Meaning                                                                                                                                 |
| ------------------------------------------------------------- | ------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------- |
| `MAGENTO_VERSION`                                             | (none)                                            | Magento version from `versions.json` for the PHP version of the image, for example `2.4.8-p5`, or a minor version such as `2.4.8`       |
| `BASE_URL`                                                    | `localhost`                                       | Host name, without scheme                                                                                                               |
| `FULL_URL`                                                    | `https://${BASE_URL}`                             | Base URL that Magento uses                                                                                                              |
| `PLUGIN_VERSION`                                              | (empty)                                           | A plugin release, for example `5.11.1`. Empty: the newest release on Packagist. For a branch, mount a checkout                          |
| `ADMIN_USER` / `ADMIN_PASSWORD`                               | `admin` / `admin123`                              | Admin login that the install creates. The log hides a password that is not the default                                                  |
| `FIRST_INSTALL_COMMAND`                                       | (empty)                                           | A shell command that runs once in the Magento root, after `setup:install`, for example the fixture tool. When it fails, the start stops |
| `DB_HOST` / `DB_PORT` / `DB_NAME` / `DB_USER` / `DB_PASSWORD` | `db` / `3306` / `magento` / `magento` / `magento` | Database connection                                                                                                                     |
| `OPENSEARCH_HOST` / `OPENSEARCH_PORT`                         | `opensearch` / `9200`                             | Search engine, over http                                                                                                                |
| `SMTP_HOST`                                                   | (empty)                                           | Mail goes to `$SMTP_HOST:1025`, for example Mailpit. Without it, sending a mail fails                                                   |

### Notes

- The image disables two-factor authentication (`Magento_TwoFactorAuth`, `Magento_AdminAdobeImsTwoFactorAuth`) and all PayPal Braintree modules (`PayPal_Braintree*`). The Braintree admin script needs Prototype.js, which the Magento admin does not load. It stops the JavaScript on every configuration page, also the MyParcel settings. The install also turns off the captcha and forced password changes, and keeps an admin session for a day.
- Composer blocks no package with a security advisory (`policy.advisories.block` is `false`), so a developer can also install an old plugin release. The Composer audit shows each advisory as a warning. The Magento testshop of plugin-test-shops-infra does the same.
- The first start installs Magento with the dependency versions of that day. A restart keeps them, also after a new image. To get newer dependencies, remove the volumes with `docker compose down -v`, or run `composer update` in the php container as `www-data` (`docker compose exec --user www-data php composer update`). Files that root creates break the shop.
- The start installs Magento only into an empty volume. An installed shop keeps its patch when `MAGENTO_VERSION` is its minor version, such as `2.4.8`, also after a new image with another patch. When `MAGENTO_VERSION` is another version, the start stops: remove the volumes with `docker compose down -v`.
- The start uses a checkout at `/var/www/html/plugins/magento` or `/var/www/html/plugins/sdk` when that folder has a `composer.json`. Composer links it into `vendor/`. A plugin checkout together with `PLUGIN_VERSION` stops the start. The SDK checkout installs with the version in its `composer.json`. Without `PLUGIN_VERSION`, Composer installs the newest plugin release that fits the SDK checkout, which can be an older release. With `PLUGIN_VERSION` or a plugin checkout, a version that does not fit the SDK constraint of the plugin stops the start.
- The start installs the plugin again when `PLUGIN_VERSION` changes, or when a checkout is mounted or removed. A restart keeps the installed release. To get a newer release, or after a branch switch that changes the `composer.json` of a checkout, run `composer update --with-dependencies myparcelnl/magento myparcelnl/sdk` and `bin/magento setup:upgrade` in the php container as `www-data`.
- `ADMIN_USER` counts only on the first install. To use another user name, remove the volumes with `docker compose down -v`. On a `FULL_URL` that is not local, a changed `ADMIN_USER` stops the start.
- A `FULL_URL` is local when its host is `localhost`, a loopback address, a private IPv4 address or `*.dev.myparcel.nl`. On a URL that is not local, for example a tunnel, the start stops when `ADMIN_PASSWORD` is the default `admin123`. With another password, the start sets `ADMIN_PASSWORD` on the admin user at each start.

## Contributing

Requirements:

- Node.js 24, version 24.21 or later
- pnpm 12, version 12.11 or later
- No Volta on your machine. Its `yarn` does not go through corepack, so the `packageManager` field in `package.json` does not stop it.

Install the dependencies with `pnpm install`.
