# MyParcel Docker Images

Docker images that MyParcel uses to develop and test its open source projects. There are
images for PHP and WordPress. Use them to run and test PHP code and WordPress plugins on
your own machine or in CI. The images have `linux/amd64` and `linux/arm64` variants.

## Usage

The images are public on the GitHub Container Registry:

```bash
docker pull ghcr.io/myparcelnl/php-xd:8.4
docker pull ghcr.io/myparcelnl/wordpress:latest
```

## Contents

## php-xd

[View on GitHub Container Registry 📦](https://ghcr.io/myparcelnl/php-xd)

PHP images on Ubuntu 24.04 with php-fpm and php-cli from [packages.sury.org](https://packages.sury.org/php/README.txt) (Ondřej Surý), Composer 2, pcov and XDebug installed. XDebug and pcov are off by default. Use them for both CLI and web applications. `php-fpm` listens on port 9000.

Every image uses the same base, so switching PHP versions only means switching the tag: `ghcr.io/myparcelnl/php-xd:<version>`.

The working directory is `/app`. To run a command on the code in the current directory:

```bash
docker run --rm -v "$PWD:/app" ghcr.io/myparcelnl/php-xd:8.4 composer install
```

To turn on XDebug, set the environment variable `XDEBUG_MODE`, for example to `debug` or
`coverage`. XDebug connects to `host.docker.internal`. To use pcov, run PHP with
`-dpcov.enabled=1`. The build argument `PHP_VERSION` sets the PHP version.

The images are rebuilt every week. PHP versions that are end of life (7.4, 8.0, 8.1) only get the security fixes that packages.sury.org backports.

An image that you build on `php-xd` only picks up a new `php-xd` when you pull it, for example with `docker compose build --pull`.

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

WordPress development images based on `php-xd`, with pnpm 12 to build the JS of a plugin. The images have no Node.js: pnpm downloads the version from `devEngines.runtime` in the `package.json` of the plugin.

Before November 2026 the `wordpress` images had Node.js and Yarn. Docker keeps using a local image until you pull a new one. After that, a plugin branch that is still on Yarn fails with `ERR_PNPM_OTHER_PM_EXPECTED`. Rebase that branch onto `main`, which brings pnpm. When that is not possible, build the JS with Yarn on your own machine. The weekly cleanup deletes the older images, so you cannot pin one.

The image has no WordPress in it. The first start downloads WordPress, installs it, and
installs and activates the plugins and the theme. It needs a MySQL database. The images
have XDebug in `debug` mode, Blackfire, Vim and Zsh. Do not use them in production.

The tags are `<WordPress version>-php<PHP version>`. `latest` is the newest WordPress
version on PHP 8.4.

### Run a shop

This `docker-compose.yml` starts a shop on <http://localhost:8130> with your plugin. Set
`DB_PASSWORD` in your shell or in `.env` first.

```yaml
services:
  wordpress:
    image: ghcr.io/myparcelnl/wordpress:latest
    ports:
      - '127.0.0.1:8130:80'
    environment:
      WITH_NGINX: 1
      FULL_URL: http://localhost:8130
      WP_URL_REPLACE: http://localhost:8130
      DB_PASSWORD: ${DB_PASSWORD:?}
      WP_ADMIN_EMAIL: admin@example.com
      WP_CUSTOMER_EMAIL: customer@example.com
    volumes:
      - ./my-plugin:/tmp/plugins/my-plugin
    depends_on:
      db:
        condition: service_healthy

  db:
    image: mysql:8.4
    environment:
      MYSQL_DATABASE: wordpress
      MYSQL_USER: wordpress
      MYSQL_PASSWORD: ${DB_PASSWORD:?}
      MYSQL_ROOT_PASSWORD: ${DB_PASSWORD:?}
    healthcheck:
      test: ['CMD', 'mysqladmin', 'ping', '-h', '127.0.0.1']
      interval: 5s
      retries: 30
```

Each folder in `/tmp/plugins` is linked into WordPress and activated. The folder name is
the plugin name. The first start activates these plugins before it installs WooCommerce. When
your plugin requires WooCommerce, run `docker compose restart wordpress` after the first start
to activate it.

### Environment variables

The `Dockerfile` and `config/wordpress/wp-cli.template.yml` in `images/wordpress` hold the
default values. The default admin and customer logins are for local use only. Always set
`WP_ADMIN_EMAIL` and `WP_CUSTOMER_EMAIL`: WordPress rejects the default addresses, and then does
not install the shop.

| Variable                                                           | What it sets                                                              |
| ------------------------------------------------------------------ | ------------------------------------------------------------------------- |
| `WITH_NGINX`                                                       | `1` starts nginx on port 80. Without it, only php-fpm runs, on port 9000. |
| `WP_URL_REPLACE`                                                   | The URL of the shop.                                                      |
| `FULL_URL`                                                         | The URL in the "WordPress is ready" message.                              |
| `DB_HOST`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`                     | The database connection, on port 3306.                                    |
| `DB_PREFIX`                                                        | The table prefix.                                                         |
| `WP_VERSION`                                                       | The WordPress version that the first start downloads.                     |
| `WP_LOCALE`, `WP_SITE_NAME`                                        | The language and the title of the shop.                                   |
| `WP_PLUGINS`                                                       | Plugins to download from wordpress.org, separated by commas.              |
| `WP_SKIP_PLUGINS`                                                  | Any value: link the plugins, but do not install or activate them.         |
| `WP_THEMES`                                                        | The theme to install and activate.                                        |
| `WP_ADMIN_USER`, `WP_ADMIN_PASSWORD`, `WP_ADMIN_EMAIL`             | The admin login.                                                          |
| `WP_CUSTOMER_USER`, `WP_CUSTOMER_PASSWORD`, `WP_CUSTOMER_EMAIL`    | The customer login.                                                       |
| `WP_DEBUG`, `WP_DEBUG_DISPLAY`, `WP_SCRIPT_QUERIES`, `SAVEQUERIES` | The WordPress debug constants.                                            |
| `WP_ALTERNATE_WP_CRON`                                             | The constant `ALTERNATE_WP_CRON`.                                         |
| `DISPLAY_ERRORS`                                                   | The PHP setting `display_errors`.                                         |
| `XDEBUG_MODE`                                                      | The XDebug mode.                                                          |

The build arguments are `WP_VERSION`, `PHP_VERSION`, `PNPM_VERSION` and `ROOT_DIR`, the folder
of WordPress.

### WordPress versions

All versions returned by [the WordPress API](https://api.wordpress.org/core/version-check/1.7/), excluding end-of-life 4.x releases (support floor: 5.2+; CI builds 5.0+).

### PHP versions

- 7.4
- 8.2
- 8.3
- 8.4
- 8.5
- 8.6

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) before you open an issue or a pull request.
