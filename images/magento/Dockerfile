# syntax=docker/dockerfile:1
# The php container of a Magento shop: php-fpm, Composer and Magento Open Source. The start installs the MyParcel
# plugin and, in production mode, compiles. nginx, MariaDB and OpenSearch run in their own containers. Magento is in
# /opt/magento; the entrypoint copies it into the shared web-data volume at /var/www/html, which is empty in the image.
ARG PHP_VERSION="8.3"

FROM ghcr.io/myparcelnl/php-xd:${PHP_VERSION} AS base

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

RUN phpenmod magento && \
    mkdir -p /opt/magento /var/www/html && \
    chown www-data:www-data /opt/magento /var/www /var/www/html

##########
# Magento
##########
FROM base AS magento

ARG PHP_VERSION
ARG MAGENTO_VERSION="2.4.8-p5"

ENV COMPOSER_HOME=/var/www/.composer \
    COMPOSER_CACHE_DIR=/tmp/.cache/composer \
    COMPOSER_NO_INTERACTION=1 \
    MAGENTO_VERSION=${MAGENTO_VERSION}

WORKDIR /opt/magento
USER www-data

# A new value runs Composer again instead of using the cached layers. CI passes the run date, so that the
# weekly build gets the Magento and dependency fixes.
ARG CACHE_BUST=""

# The accepted advisories of MAGENTO_VERSION, so that a plain docker build needs no other build argument
COPY versions.json /tmp/versions.json

# The cache mount keeps the Composer cache out of the image layers.
# The accepted advisories go to the global config for create-project, then to the project's composer.json.
RUN --mount=type=cache,target=/tmp/.cache/composer,uid=33,gid=33 \
    advisories="$(jq -ce --arg v "$MAGENTO_VERSION" 'first(.[] | select(.magento == $v)) | .accepted_advisories // []' /tmp/versions.json)" \
      || { echo "Magento $MAGENTO_VERSION is not in versions.json" >&2; exit 1; } && \
    mkdir -p "$COMPOSER_HOME" && \
    jq -n --argjson ids "$advisories" '{config: {policy: {advisories: {"ignore-id": $ids}}}}' \
      > "$COMPOSER_HOME/config.json" && \
    composer create-project --repository-url=https://mirror.mage-os.org/ \
      "magento/project-community-edition:${MAGENTO_VERSION}" . && \
    rm "$COMPOSER_HOME/config.json" && \
    # Drop repo.magento.com: it needs keys
    jq --argjson ids "$advisories" \
      'del(.repositories) | if ($ids | length) > 0 then .config.policy.advisories["ignore-id"] = $ids else . end' \
      composer.json > composer.json.new && \
    mv composer.json.new composer.json && \
    composer config repositories.mage-os composer https://mirror.mage-os.org/ && \
    # The plugin releases need the SDK beta; prefer-stable keeps every other package stable
    composer config minimum-stability beta && \
    composer config prefer-stable true

# Community language packs (Magento Community Engineering, Crowdin) for the locales of locales.sh; en_US is in core
RUN --mount=type=cache,target=/tmp/.cache/composer,uid=33,gid=33 \
    packs="$(/usr/local/lib/magento-scripts/build/locales.sh | grep -vx en_US | tr 'A-Z' 'a-z' | sed 's#^#community-engineering/language-#')" && \
    composer require ${packs}

# Writes app/etc/config.php with the disabled modules of scripts/build/disabled-modules.sh. There is no database, and
# each container makes its own env.php on install.
RUN /usr/local/lib/magento-scripts/build/enable-modules.sh && \
    rm -f app/etc/env.php

# The entrypoint copies /opt/magento into the web-data volume when this stamp differs from the one there
RUN printf '%s\n' "${MAGENTO_VERSION}-php${PHP_VERSION}-$(date -u +%Y%m%dT%H%M%SZ)" > .build-stamp

USER root
WORKDIR /var/www/html
ENV PATH="/var/www/html/bin:${PATH}"

# Last, so that a change in the start scripts does not rebuild Magento
COPY scripts/*.sh /usr/local/lib/magento-scripts/

LABEL org.opencontainers.image.source="https://github.com/myparcelnl/docker-images" \
      org.opencontainers.image.description="php container for a Magento Open Source shop. The start installs the MyParcel plugin." \
      org.opencontainers.image.version="${MAGENTO_VERSION}-php${PHP_VERSION}"

EXPOSE 9000

CMD ["/usr/local/lib/magento-scripts/entrypoint.sh"]
