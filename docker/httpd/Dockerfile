# Matches the web hoster: PHP 8.5.14 with Apache 2.4 on Debian 12 (bookworm)
FROM php:8.5.14-apache-bookworm

RUN mv "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini" \
 && docker-php-ext-install mysqli pdo_mysql \
 && a2enmod rewrite headers

# Prefer IPv6 for outgoing connections, see gai.conf
COPY gai.conf /etc/gai.conf
