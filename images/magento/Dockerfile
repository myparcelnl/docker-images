# syntax=docker/dockerfile:1
# The php container of a Magento shop: php-fpm, Composer and the start scripts. The first start installs Magento of
# MAGENTO_VERSION into the web-data volume at /var/www/html, then the MyParcel plugin, and in production mode compiles.
# nginx, MariaDB and OpenSearch run in their own containers.
ARG PHP_VERSION="8.3"

FROM ghcr.io/myparcelnl/php-xd:${PHP_VERSION}

ARG PHP_VERSION
ARG DEBIAN_FRONTEND=noninteractive

# PHP extensions from the Adobe Open Source requirements that php-xd does not have. ftp, sockets and the other
# extensions of php-common come with php-cli. PHP 8.5 has OPcache built in and the PPA has no package for it.
# gmp: without it, web-token/jwt-framework is slow on RSA tokens (PKSA-nw7t-jkd4-nbqj).
RUN apt-get update && \
    opcache="php${PHP_VERSION}-opcache" && \
    if [ "$PHP_VERSION" = "8.5" ]; then opcache=""; fi && \
    apt-get install -y --no-install-recommends \
      php${PHP_VERSION}-bcmath \
      php${PHP_VERSION}-gd \
      php${PHP_VERSION}-gmp \
      php${PHP_VERSION}-intl \
      php${PHP_VERSION}-soap \
      php${PHP_VERSION}-xsl \
      php${PHP_VERSION}-zip \
      ${opcache} \
      curl \
      git \
      jq \
      less \
      mariadb-client \
      msmtp \
      procps \
      rsync \
      unzip \
      vim \
      zsh \
    && \
    rm -rf /var/lib/apt/lists/* && \
    for ext in bcmath ctype curl dom fileinfo ftp gd gmp intl mbstring pcov pdo_mysql simplexml soap sockets sodium xdebug xsl zip "Zend OPcache"; do \
      php -m | grep -qixF "$ext" || { echo "PHP extension $ext is missing" >&2; exit 1; }; \
    done

COPY config/php/magento.ini ${PHP_INI_DIR}/mods-available/
COPY config/php-fpm/        ${PHP_INI_DIR}/fpm/pool.d/
COPY config/bin/            /usr/local/bin/
COPY scripts/build/         /usr/local/lib/magento-scripts/build/

ENV COMPOSER_HOME=/var/www/.composer \
    COMPOSER_CACHE_DIR=/tmp/.cache/composer \
    COMPOSER_NO_INTERACTION=1

RUN phpenmod magento && \
    mkdir -p /var/www/html "$COMPOSER_HOME" && \
    chown www-data:www-data /var/www /var/www/html "$COMPOSER_HOME"

WORKDIR /var/www/html
ENV PATH="/var/www/html/bin:${PATH}"

# The start reads the Magento versions of this PHP version and their accepted advisories
COPY versions.json /usr/local/lib/magento-scripts/
# Last, so that a change in the start scripts does not rebuild the layers above
COPY scripts/*.sh /usr/local/lib/magento-scripts/

LABEL org.opencontainers.image.source="https://github.com/myparcelnl/docker-images" \
      org.opencontainers.image.description="php container for a Magento Open Source shop. The start installs Magento and the MyParcel plugin." \
      org.opencontainers.image.version="php${PHP_VERSION}"

EXPOSE 9000

CMD ["/usr/local/lib/magento-scripts/entrypoint.sh"]
