# The php container of a Magento shop. The first start installs Magento and the MyParcel plugin, see the README.
ARG PHP_VERSION="8.3"

FROM ghcr.io/myparcelnl/php-xd:${PHP_VERSION}

ARG PHP_VERSION
ARG DEBIAN_FRONTEND=noninteractive

# Extensions that Magento needs and php-xd does not have. PHP 8.5 and later have OPcache built in.
# gmp: without it, web-token/jwt-framework is slow on RSA tokens (PKSA-nw7t-jkd4-nbqj).
RUN apt-get update && \
    opcache="php${PHP_VERSION}-opcache" && \
    if dpkg --compare-versions "$PHP_VERSION" ge 8.5; then opcache=""; fi && \
    apt-get install -y --no-install-recommends \
      php${PHP_VERSION}-bcmath \
      php${PHP_VERSION}-gd \
      php${PHP_VERSION}-gmp \
      php${PHP_VERSION}-intl \
      php${PHP_VERSION}-soap \
      php${PHP_VERSION}-zip \
      ${opcache} \
      git \
      jq \
      mariadb-client \
      msmtp \
      vim \
      zsh \
    && \
    rm -rf /var/lib/apt/lists/*

COPY config/php/mods-available/ ${PHP_INI_DIR}/mods-available/
COPY config/php-fpm/        ${PHP_INI_DIR}/fpm/pool.d/

ENV COMPOSER_HOME=/var/www/.composer \
    COMPOSER_CACHE_DIR=/tmp/.cache/composer \
    COMPOSER_NO_INTERACTION=1

RUN phpenmod magento && \
    mkdir -p /var/www/html "$COMPOSER_HOME" && \
    chown www-data:www-data /var/www /var/www/html "$COMPOSER_HOME"

WORKDIR /var/www/html
ENV PATH="/var/www/html/bin:${PATH}"

# The start reads the Magento versions of this PHP version
COPY versions.json /usr/local/lib/magento-scripts/
# Last, so that a change in the start scripts does not rebuild the layers above
COPY scripts/ /usr/local/lib/magento-scripts/

LABEL org.opencontainers.image.source="https://github.com/myparcelnl/docker-images"

CMD ["/usr/local/lib/magento-scripts/entrypoint.sh"]
