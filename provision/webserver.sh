#!/bin/bash
set -ex

sed -i 's/\r$//' /vagrant/.env
source /vagrant/.env

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y nginx nfs-common

# 1. Montar carpeta WordPress por NFS al arrancar (idempotente)
mkdir -p /var/www/wordpress
FSTAB_LINE="${IP_NFS}:/var/www/wordpress /var/www/wordpress nfs defaults,_netdev 0 0"
grep -qF "${IP_NFS}:/var/www/wordpress" /etc/fstab || echo "$FSTAB_LINE" >> /etc/fstab
mountpoint -q /var/www/wordpress || mount /var/www/wordpress

# 2. Configurar Nginx: PHP-FPM remoto por TCP, cabecera con hostname e IP real del visitante
grep -q "client_max_body_size" /etc/nginx/nginx.conf || sed -i "/http {/a \    client_max_body_size 64M;" /etc/nginx/nginx.conf

cat <<EOF > /etc/nginx/sites-available/default
server {
    listen 80 default_server;
    server_name _;

    root /var/www/wordpress;
    index index.php index.html;

    # Registrar la IP real del visitante enviada por el balanceador
    set_real_ip_from ${IP_BALANCER};
    real_ip_header X-Forwarded-For;
    real_ip_recursive on;

    # Cabecera identificando qué servidor web responde
    add_header X-Server-Name \$hostname always;

    location / {
        try_files \$uri \$uri/ /index.php?\$args;
    }

    location ~ \.php\$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass ${IP_NFS}:9000;
        fastcgi_param SCRIPT_FILENAME \$document_root\$fastcgi_script_name;
    }

    location ~ /\.ht {
        deny all;
    }
}
EOF

nginx -t
systemctl enable nginx
systemctl restart nginx