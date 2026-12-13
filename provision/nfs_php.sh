#!/bin/bash
set -ex

sed -i 's/\r$//' /vagrant/.env
source /vagrant/.env

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y nfs-kernel-server php-fpm php-mysql php-curl php-gd php-intl php-mbstring php-xml php-zip mariadb-client curl

# 1. Configurar PHP-FPM escuchando en TCP (192.168.56.13:9000) solo para los dos webservers
PHP_POOL="/etc/php/8.2/fpm/pool.d/www.conf"
PHP_INI="/etc/php/8.2/fpm/php.ini"

sed -i "s|^listen = .*|listen = ${IP_NFS}:9000|" "$PHP_POOL"
if grep -q "^;*listen.allowed_clients" "$PHP_POOL"; then
  sed -i "s|^;*listen.allowed_clients.*|listen.allowed_clients = ${IP_WEB1},${IP_WEB2}|" "$PHP_POOL"
else
  echo "listen.allowed_clients = ${IP_WEB1},${IP_WEB2}" >> "$PHP_POOL"
fi

sed -i "s/^upload_max_filesize = .*/upload_max_filesize = 64M/" "$PHP_INI"
sed -i "s/^post_max_size = .*/post_max_size = 64M/" "$PHP_INI"

systemctl enable php8.2-fpm
systemctl restart php8.2-fpm

# 2. Preparar carpeta compartida y exportarla por NFS con root_squash solo a los 2 webservers
mkdir -p /var/www/wordpress

cat <<EOF > /etc/exports
/var/www/wordpress ${IP_WEB1}(rw,sync,no_subtree_check,root_squash) ${IP_WEB2}(rw,sync,no_subtree_check,root_squash)
EOF

exportfs -ra
systemctl enable nfs-kernel-server
systemctl restart nfs-kernel-server

# 3. Instalar WP-CLI y desplegar WordPress (idempotente)
if [ ! -f /usr/local/bin/wp ]; then
  curl -sO https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar
  chmod +x wp-cli.phar
  mv wp-cli.phar /usr/local/bin/wp
fi

if [ ! -f /var/www/wordpress/wp-config.php ]; then
  wp core download --path=/var/www/wordpress --allow-root
  wp config create --path=/var/www/wordpress --dbname="$DB_NAME" --dbuser="$DB_USER" --dbpass="$DB_PASS" --dbhost="$IP_HAPROXY" --allow-root

  # Ajustes para trabajar detrás de balanceador inverso
  wp config set FORCE_SSL_ADMIN false --raw --path=/var/www/wordpress --allow-root
  sed -i "/\/\* That's all, stop editing!/i if (isset(\$_SERVER['HTTP_X_FORWARDED_PROTO']) && \$_SERVER['HTTP_X_FORWARDED_PROTO'] === 'https') { \$_SERVER['HTTPS'] = 'on'; }\nif (isset(\$_SERVER['HTTP_X_FORWARDED_HOST'])) { \$_SERVER['HTTP_HOST'] = \$_SERVER['HTTP_X_FORWARDED_HOST']; }" /var/www/wordpress/wp-config.php

  wp core install --path=/var/www/wordpress --url="$WP_URL" --title="$WP_TITLE" --admin_user="$WP_ADMIN_USER" --admin_password="$WP_ADMIN_PASS" --admin_email="$WP_ADMIN_EMAIL" --skip-email --allow-root
  wp language core install es_ES --activate --path=/var/www/wordpress --allow-root
  wp option update timezone_string "Europe/Madrid" --path=/var/www/wordpress --allow-root
  wp rewrite structure '/%postname%/' --path=/var/www/wordpress --allow-root

  # Tema distinto al de defecto y entrada propia
  wp theme install astra --activate --path=/var/www/wordpress --allow-root
  wp post create --post_type=post --post_status=publish --post_title="Despliegue en Alta Disponibilidad de Imanol" --post_content="WordPress funcionando sobre 4 capas con Nginx, NFS, PHP-FPM remoto, HAProxy y clúster MariaDB Galera." --path=/var/www/wordpress --allow-root
fi

chown -R www-data:www-data /var/www/wordpress
find /var/www/wordpress -type d -exec chmod 755 {} \;
find /var/www/wordpress -type f -exec chmod 644 {} \;
chmod 640 /var/www/wordpress/wp-config.php