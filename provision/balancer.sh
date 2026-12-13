#!/usr/bin/env bash
set -euo pipefail

ROLE="${1:-MASTER}"
PRIORITY="${2:-100}"

sed -i 's/\r$//' /vagrant/.env
set -a
source /vagrant/.env
set +a

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y nginx keepalived

cat <<EOF > /etc/nginx/conf.d/balancer.conf
log_format balancer_log '\$remote_addr - \$remote_user [\$time_local] "\$request" '
                        '\$status \$body_bytes_sent "\$http_referer" '
                        '"\$http_user_agent" -> upstream: \$upstream_addr';

upstream backend_web {
    server ${IP_WEB1}:80 max_fails=2 fail_timeout=5s;
    server ${IP_WEB2}:80 max_fails=2 fail_timeout=5s;
}

server {
    listen 80 default_server;
    server_name _;

    access_log /var/log/nginx/access.log balancer_log;

    location / {
        proxy_pass http://backend_web;
        proxy_http_version 1.1;
        proxy_set_header Host \$http_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header X-Forwarded-Host \$http_host;
    }
}
EOF

rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl enable --now nginx
systemctl reload nginx

cat <<EOF > /etc/keepalived/keepalived.conf
vrrp_script chk_nginx {
    script "/usr/bin/pgrep nginx"
    interval 2
    weight 2
}

vrrp_instance VI_IMANOL {
    state ${ROLE}
    interface eth1
    virtual_router_id 51
    priority ${PRIORITY}
    advert_int 1

    authentication {
        auth_type PASS
        auth_pass ImanolHA26
    }

    virtual_ipaddress {
        ${IP_FLOTANTE}/24
    }

    track_script {
        chk_nginx
    }
}
EOF

systemctl enable --now keepalived
systemctl restart keepalived