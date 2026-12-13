#!/bin/bash
set -ex

sed -i 's/\r$//' /vagrant/.env
source /vagrant/.env

NODE_NUM=$1
NODE_IP=$2
NODE_NAME=$(hostname)

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y mariadb-server galera-4 rsync

# Configurar MariaDB para escuchar solo en su IP interna
sed -i "s/^bind-address.*/bind-address = ${NODE_IP}/" /etc/mysql/mariadb.conf.d/50-server.cnf

# Fichero de configuración del clúster Galera (sobrescritura limpia e idempotente)
cat <<EOF > /etc/mysql/mariadb.conf.d/60-galera.cnf
[mysqld]
binlog_format=ROW
default-storage-engine=innodb
innodb_autoinc_lock_mode=2
bind-address=${NODE_IP}

wsrep_on=ON
wsrep_provider=/usr/lib/galera/libgalera_smm.so
wsrep_cluster_name="${CLUSTER_NAME}"
wsrep_cluster_address="gcomm://${IP_DB1},${IP_DB2},${IP_DB3}"
wsrep_sst_method=rsync

wsrep_node_address="${NODE_IP}"
wsrep_node_name="${NODE_NAME}"
EOF

if [ "$NODE_NUM" == "1" ]; then
  # Comprobar si el clúster ya está activo (idempotencia)
  if ! mysql -e "SHOW STATUS LIKE 'wsrep_cluster_size';" 2>/dev/null | grep -q "wsrep_cluster_size"; then
    systemctl stop mariadb
    galera_new_cluster
  fi

  # Crear base de datos y usuarios (wp_user solo desde la IP de HAProxy)
  mysql -u root <<EOF
CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '${DB_USER}'@'${IP_HAPROXY}' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'${IP_HAPROXY}';
CREATE USER IF NOT EXISTS '${HAPROXY_CHECK_USER}'@'${IP_HAPROXY}';
FLUSH PRIVILEGES;
EOF
else
  sleep 5
  systemctl restart mariadb
fi