#!/bin/bash
set -ex

sed -i 's/\r$//' /vagrant/.env
source /vagrant/.env

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y nginx

cat <<EOF > /etc/nginx/conf.d/balancer.conf
log_format balancer_log '\$remote_addr - \$remote_user [\$time_local] "\$request" '
                        '\$status \$body_bytes_sent "\$http_referer" '
                        '"\$http_user_agent" -> upstream: \$upstream_addr';

upstream backend_web {
    server ${IP_WEB1}:80 max_fails=2 fail_timeout=5s;
    server ${IP_WEB2}:80 max_fails=2 fail_timeout=5s;
}
EOF

cat <<EOF > /etc/nginx/sites-available/default
server {
    listen 80 default_server;
    server_name _;

    client_max_body_size 64M;
    access_log /var/log/nginx/access.log balancer_log;

    location / {
        proxy_pass http://backend_web;
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header X-Forwarded-Host \$http_host;
        proxy_next_upstream error timeout http_502 http_503 http_504;
    }
}
EOF

nginx -t
systemctl enable nginx
systemctl restart nginx