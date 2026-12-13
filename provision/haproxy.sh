#!/bin/bash
set -ex

sed -i 's/\r$//' /vagrant/.env
source /vagrant/.env

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y haproxy mariadb-client

cat <<EOF > /etc/haproxy/haproxy.cfg
global
    log /dev/log local0
    log /dev/log local1 notice
    chroot /var/lib/haproxy
    stats socket /run/haproxy/admin.sock mode 660 level admin
    stats timeout 30s
    user haproxy
    group haproxy
    daemon

defaults
    log     global
    mode    tcp
    option  tcplog
    option  dontlognull
    timeout connect 5000ms
    timeout client  50000ms
    timeout server  50000ms

listen mariadb_cluster
    bind ${IP_HAPROXY}:3306
    mode tcp
    balance roundrobin
    option mysql-check user ${HAPROXY_CHECK_USER}
    server serverdatosImanol ${IP_DB1}:3306 check inter 2000 rise 2 fall 3
    server serverdatos2Imanol ${IP_DB2}:3306 check inter 2000 rise 2 fall 3
    server serverdatos3Imanol ${IP_DB3}:3306 check inter 2000 rise 2 fall 3
EOF

haproxy -c -f /etc/haproxy/haproxy.cfg
systemctl enable haproxy
systemctl restart haproxy