# Práctica: Despliegue de WordPress en Alta Disponibilidad (4 capas) sobre pila LEMP, NFS, HAProxy y MariaDB Galera


## 1. Introducción y arquitectura de red

En esta práctica se despliega el gestor de contenidos **WordPress** sobre una infraestructura en **alta disponibilidad (HA) de 4 capas** basada en una pila **LEMP** (Linux, Nginx, MariaDB y PHP-FPM) utilizando **Vagrant** y **VirtualBox** sobre imágenes `debian/bookworm64`. Todo el aprovisionamiento se ejecuta de forma automatizada mediante scripts de **Bash** idempotentes al lanzar `vagrant up`.

### Esquema de la infraestructura

```text
                        [ Equipo Anfitrión (localhost:8080) ]
                                         │
                                  (Port Forwarding)
                                         ▼
              ┌─────────────────────────────────────────────────────┐
              │ CAPA 1: balanceadorImanol (192.168.56.10) - Nginx   │
              └──────────────────────────┬──────────────────────────┘
                                         │  Red interna aislada (192.168.56.0/24)
                        ┌────────────────┴────────────────┐
                        ▼                                 ▼
      ┌──────────────────────────────────┐  ┌──────────────────────────────────┐
      │ CAPA 2: serverweb1Imanol (.11)   │  │ CAPA 2: serverweb2Imanol (.12)   │
      │ Nginx (X-Server-Name + Real-IP)  │  │ Nginx (X-Server-Name + Real-IP)  │
      └─────────────────┬────────────────┘  └─────────────────┬────────────────┘
                        └────────────────┬────────────────────┘
                                         │  NFS (/var/www/wordpress) + FastCGI TCP (:9000)
                                         ▼
              ┌─────────────────────────────────────────────────────┐
              │ CAPA 2: serverNFSImanol (192.168.56.13)             │
              │ Servidor NFS (root_squash) + PHP-FPM + WP-CLI       │
              └──────────────────────────┬──────────────────────────┘
                                         │  MySQL TCP (:3306)
                                         ▼
              ┌─────────────────────────────────────────────────────┐
              │ CAPA 3: proxyBBDDImanol (192.168.56.20) - HAProxy   │
              └─────────┬────────────────┬────────────────┬─────────┘
                        │                │                │  Replicación síncrona Galera
                        ▼                ▼                ▼
      ┌───────────────────────┐ ┌───────────────────────┐ ┌───────────────────────┐
      │ serverdatosImanol     │ │ serverdatos2Imanol    │ │ serverdatos3Imanol    │
      │ (192.168.56.31)       │ │ (192.168.56.32)       │ │ (192.168.56.33)       │
      └───────────────────────┘ └───────────────────────┘ └───────────────────────┘
                                  CAPA 4: Clúster MariaDB Galera
```

### Direccionamiento IP y asignación de recursos

Las capas 2, 3 y 4 están conectadas exclusivamente a una red interna de VirtualBox (`red_interna_imanol`, subred `192.168.56.0/24`) sin exposición al equipo anfitrión. Únicamente `balanceadorImanol` dispone de redirección de puerto (`8080 -> 80`). Para optimizar el consumo de memoria RAM en el equipo anfitrión, se asignan **768 MB** a cada nodo del clúster Galera y **512 MB** al resto de máquinas virtuales (4.864 MB en total).

| Orden | Máquina (Hostname) | Capa | Dirección IP | RAM | Puerto expuesto | Función principal |
| :---: | :--- | :--- | :--- | :---: | :---: | :--- |
| **1** | `serverdatosImanol` | Capa 4 (Datos) | `192.168.56.31` | 768 MB | Ninguno | Nodo 1 MariaDB Galera (inicializa el clúster) |
| **2** | `serverdatos2Imanol` | Capa 4 (Datos) | `192.168.56.32` | 768 MB | Ninguno | Nodo 2 MariaDB Galera |
| **3** | `serverdatos3Imanol` | Capa 4 (Datos) | `192.168.56.33` | 768 MB | Ninguno | Nodo 3 MariaDB Galera |
| **4** | `proxyBBDDImanol` | Capa 3 (Proxy BD) | `192.168.56.20` | 512 MB | Ninguno | Balanceador TCP HAProxy (`:3306`) |
| **5** | `serverNFSImanol` | Capa 2 (BackEnd) | `192.168.56.13` | 512 MB | Ninguno | Servidor NFS + PHP-FPM (`:9000`) + WordPress |
| **6** | `serverweb1Imanol` | Capa 2 (BackEnd) | `192.168.56.11` | 512 MB | Ninguno | Servidor web Nginx 1 + cliente NFS |
| **7** | `serverweb2Imanol` | Capa 2 (BackEnd) | `192.168.56.12` | 512 MB | Ninguno | Servidor web Nginx 2 + cliente NFS |
| **8** | `balanceadorImanol` | Capa 1 (Pública) | `192.168.56.10` | 512 MB | `8080 -> 80` | Balanceador frontal Nginx |

![Estado de las 8 máquinas y puerto expuesto únicamente en el balanceador](img/1_estado_maquinas.png)

---

## 2. Estructura del proyecto

El repositorio contiene un fichero `Vagrantfile`, un script de aprovisionamiento por cada rol funcional (reutilizando `db_node.sh` para los tres nodos de base de datos y `webserver.sh` para los dos servidores web) y la plantilla `.env.example`:

```text
lemp-ha-imanol/
├── Vagrantfile
├── .env.example
├── .gitignore
├── README.md
├── provision/
│   ├── db_node.sh
│   ├── haproxy.sh
│   ├── nfs_php.sh
│   ├── webserver.sh
│   └── balancer.sh
└── img/
    ├── 1_estado_maquinas.png
    ├── 2_nfs_phpfpm.png
    ├── 3_galera_cluster.png
    ├── 4_haproxy_balanceo.png
    ├── 5_balanceo_web.png
    └── 6_wordpress_ha.png
```

---

## 3. Aprovisionamiento paso a paso

### 3.1. Vagrantfile y variables de entorno (.env)

El `Vagrantfile` define las 8 máquinas en el orden de dependencias necesario: primero los tres nodos de datos (`serverdatosImanol`, `serverdatos2Imanol`, `serverdatos3Imanol`), a continuación el balanceador de base de datos (`proxyBBDDImanol`), después el almacenamiento y motor PHP (`serverNFSImanol`), seguidos de los dos servidores web (`serverweb1Imanol`, `serverweb2Imanol`) y finalmente el balanceador frontal (`balanceadorImanol`).

Todas las direcciones IP, nombres de base de datos, usuarios y contraseñas se centralizan en `.env` (excluido del control de versiones mediante `.gitignore`) y se documentan en `.env.example`.

---

### 3.2. Capa 4: Clúster MariaDB Galera (`provision/db_node.sh`)

Este script recibe como argumentos el número de nodo (`1`, `2` o `3`) y su IP interna (`192.168.56.31`, `.32` o `.33`). Instala `mariadb-server`, `galera-4` y `rsync`, restringe `bind-address` a la IP interna de cada nodo y genera `/etc/mysql/mariadb.conf.d/60-galera.cnf`:

```ini
[mysqld]
binlog_format=ROW
default-storage-engine=innodb
innodb_autoinc_lock_mode=2
bind-address=192.168.56.31

wsrep_on=ON
wsrep_provider=/usr/lib/galera/libgalera_smm.so
wsrep_cluster_name="galera_imanol"
wsrep_cluster_address="gcomm://192.168.56.31,192.168.56.32,192.168.56.33"
wsrep_sst_method=rsync

wsrep_node_address="192.168.56.31"
wsrep_node_name="serverdatosImanol"
```

- **Nodo 1:** inicializa el clúster mediante `galera_new_cluster`, crea la base de datos `wordpress` y crea el usuario `wp_user@'192.168.56.20'` (restringido exclusivamente a la IP de HAProxy) junto con `haproxy_check@'192.168.56.20'` para las comprobaciones de salud.
- **Nodos 2 y 3:** reinician `mariadb` y se sincronizan automáticamente con el clúster primario (`wsrep_cluster_size = 3`, `Primary`, `Synced`).

![Estado sincronizado del clúster MariaDB Galera en los tres nodos](img/3_galera_cluster.png)

---

### 3.3. Capa 3: Balanceador de base de datos HAProxy (`provision/haproxy.sh`)

Instala `haproxy` en `proxyBBDDImanol` (`192.168.56.20`) y configura un bloque `listen` en modo TCP sobre el puerto `3306` con algoritmo `roundrobin` y comprobación `mysql-check user haproxy_check` para retirar automáticamente del balanceo cualquier nodo que deje de responder:

```haproxy
listen mariadb_cluster
    bind 192.168.56.20:3306
    mode tcp
    balance roundrobin
    option mysql-check user haproxy_check
    server serverdatosImanol 192.168.56.31:3306 check inter 2000 rise 2 fall 3
    server serverdatos2Imanol 192.168.56.32:3306 check inter 2000 rise 2 fall 3
    server serverdatos3Imanol 192.168.56.33:3306 check inter 2000 rise 2 fall 3
```

![Reparto de conexiones a través de HAProxy y bloqueo de acceso directo a los nodos](img/4_haproxy_balanceo.png)

---

### 3.4. Capa 2: Servidor NFS y PHP-FPM remoto (`provision/nfs_php.sh`)

En `serverNFSImanol` (`192.168.56.13`) se centralizan tanto los ficheros del CMS como la ejecución de PHP:

1. **PHP-FPM por TCP:** configura `/etc/php/8.2/fpm/pool.d/www.conf` con `listen = 192.168.56.13:9000` y `listen.allowed_clients = 192.168.56.11,192.168.56.12` para aceptar peticiones FastCGI únicamente desde los dos servidores web.
2. **Servidor NFS:** exporta `/var/www/wordpress` en `/etc/exports` exclusivamente a las IPs de los dos servidores web con `root_squash`:
   ```text
   /var/www/wordpress 192.168.56.11(rw,sync,no_subtree_check,root_squash) 192.168.56.12(rw,sync,no_subtree_check,root_squash)
   ```
3. **Despliegue de WordPress con WP-CLI:** descarga WordPress, genera `wp-config.php` apuntando a `192.168.56.20` (HAProxy), añade el soporte para cabeceras `HTTP_X_FORWARDED_PROTO` y `HTTP_X_FORWARDED_HOST` del balanceador inverso, instala el idioma `es_ES`, activa el tema **Astra** y crea una entrada inicial personalizada.

![Montaje NFS en los servidores web y PHP-FPM escuchando por TCP en serverNFSImanol](img/2_nfs_phpfpm.png)

---

### 3.5. Capa 2: Servidores web Nginx (`provision/webserver.sh`)

El mismo script aprovisiona `serverweb1Imanol` (`192.168.56.11`) y `serverweb2Imanol` (`192.168.56.12`):

1. Añade la entrada NFS en `/etc/fstab` (`192.168.56.13:/var/www/wordpress /var/www/wordpress nfs defaults,_netdev 0 0`) y monta el directorio compartido.
2. Configura Nginx para pasar las peticiones `.php` mediante `fastcgi_pass 192.168.56.13:9000;`, incluye `add_header X-Server-Name $hostname always;` en todas las respuestas y recupera la IP real del visitante con `set_real_ip_from 192.168.56.10;` y `real_ip_header X-Forwarded-For;`.

---

### 3.6. Capa 1: Balanceador de carga frontal Nginx (`provision/balancer.sh`)

Configura `balanceadorImanol` (`192.168.56.10`) con un bloque `upstream backend_web` hacia `192.168.56.11:80` y `192.168.56.12:80` (`max_fails=2 fail_timeout=5s`) y un formato de log personalizado (`balancer_log`) en `/var/log/nginx/access.log` que registra la variable `$upstream_addr` para auditar qué servidor atiende cada petición.

![Alternancia de servidores web en la cabecera X-Server-Name y registro upstream en access.log](img/5_balanceo_web.png)

![Acceso funcional a WordPress desde el equipo anfitrión en http://localhost:8080](img/6_wordpress_ha.png)

---

## 4. Cómo volver a arrancar el clúster Galera tras apagar todas las máquinas

Cuando se apagan todas las máquinas virtuales (`vagrant halt`) y se vuelven a encender (`vagrant up`), **MariaDB Galera no arranca automáticamente por seguridad** para evitar escenarios de *split-brain*, ya que ningún nodo sabe cuál contiene el último estado confirmado (*Primary Component*).

Para levantar de nuevo toda la infraestructura correctamente:

1. **Arrancar las máquinas virtuales:**
   ```bash
   vagrant up
   ```
2. **Comprobar en los tres nodos de datos cuál tiene el número de secuencia (`seqno`) más alto** (o `safe_to_bootstrap: 1`) en el fichero `/var/lib/mysql/grastate.dat`:
   ```bash
   vagrant ssh serverdatosImanol -c "sudo cat /var/lib/mysql/grastate.dat"
   vagrant ssh serverdatos2Imanol -c "sudo cat /var/lib/mysql/grastate.dat"
   vagrant ssh serverdatos3Imanol -c "sudo cat /var/lib/mysql/grastate.dat"
   ```
3. **Inicializar el clúster en el nodo más actualizado** (por ejemplo, `serverdatosImanol`; si `safe_to_bootstrap` estuviera a `0` tras un apagado brusco, se cambia previamente a `1` en `/var/lib/mysql/grastate.dat`):
   ```bash
   vagrant ssh serverdatosImanol -c "sudo galera_new_cluster"
   ```
4. **Arrancar MariaDB en los otros dos nodos** para que se unan y resincronicen:
   ```bash
   vagrant ssh serverdatos2Imanol -c "sudo systemctl start mariadb"
   vagrant ssh serverdatos3Imanol -c "sudo systemctl start mariadb"
   ```
5. **Verificar que el clúster vuelve a tener tamaño 3 y estado `Primary` / `Synced`:**
   ```bash
   vagrant ssh serverdatosImanol -c "sudo mysql -e \"SHOW STATUS WHERE Variable_name IN ('wsrep_cluster_size','wsrep_cluster_status','wsrep_local_state_comment');\""
   ```

---

## 5. Problemas encontrados y soluciones

1. **Error de espacio en disco (`VERR_DISK_FULL`) al clonar las 8 máquinas virtuales:** al crear varias instancias de `debian/bookworm64` simultáneamente, la unidad `C:` del equipo inicial se quedó sin espacio libre. **Solución:** se trasladó el entorno a un equipo con suficiente almacenamiento disponible y se ajustó la memoria de los nodos Galera a 768 MB en el `Vagrantfile`.
2. **Fallo de sincronización SST en el tercer nodo Galera (`WSREP: gcs connect failed: Operation timed out`):** al levantarse `serverdatos3Imanol` inmediatamente después de `serverdatos2Imanol`, la sincronización SST mediante `rsync` entre los dos primeros nodos aún estaba en curso y el tercer nodo agotó el tiempo de espera. **Solución:** se incluyó explícitamente el paquete `rsync` en `provision/db_node.sh`, se añadió una breve espera (`sleep 5`) en los nodos secundarios antes de iniciar `mariadb` y se verificó la unión completa de los tres nodos (`wsrep_cluster_size = 3`).
3. **Saltos de línea CRLF de Windows en `.env` y scripts Bash:** al editar ficheros en Windows, los retornos de carro `\r` provocaban errores de sintaxis al importar variables en Bash. **Solución:** se incorporó `sed -i 's/\r$//' /vagrant/.env` al inicio de todos los scripts de aprovisionamiento.
4. **Redirección errónea de WordPress detrás del balanceador inverso:** sin la cabecera `Host` original, WordPress redirigía al puerto interno `80` en lugar de `localhost:8080`. **Solución:** se configuró `proxy_set_header Host $http_host;` y `proxy_set_header X-Forwarded-Host $http_host;` en `balanceadorImanol`, junto con la asignación de `$_SERVER['HTTP_HOST']` en `wp-config.php`.


## Alta disponibilidad en la capa de balanceo (Keepalived + VRRP)

Para eliminar el punto único de fallo en la capa 1 se ha incorporado un segundo balanceador frontal (`balanceador2Imanol`, `192.168.56.15`) con la misma configuración de proxy inverso Nginx y se ha instalado **Keepalived** en ambos nodos para gestionar la **IP flotante `192.168.56.100/24`** sobre la red interna (`eth1`).

### Funcionamiento de Keepalived y protocolo VRRP

**Keepalived** implementa el protocolo **VRRP** (*Virtual Router Redundancy Protocol*, RFC 5798), que permite agrupar varios equipos bajo un mismo identificador de router virtual (`virtual_router_id 51`) para compartir una dirección IP virtual (VIP):

- **Nodo `MASTER` (`balanceadorImanol`, prioridad `100`):** posee inicialmente la IP flotante `192.168.56.100` y envía anuncios multicast VRRP cada segundo (`advert_int 1`) al resto de miembros del grupo. Además, ejecuta el script de comprobación `chk_nginx` (`/usr/bin/pgrep nginx`) cada 2 segundos para verificar que el servicio web sigue activo.
- **Nodo `BACKUP` (`balanceador2Imanol`, prioridad `90`):** permanece a la escucha de los anuncios VRRP del nodo principal. Si deja de recibirlos (por apagado de la máquina virtual o caída de Nginx), asume automáticamente el rol `MASTER` y asigna `192.168.56.100/24` a su interfaz `eth1` mediante paquetes ARP gratuitos (*Gratuitous ARP*), manteniendo el servicio operativo sin intervención manual. Cuando el nodo principal vuelve a estar disponible con prioridad `100`, recupera la titularidad de la IP flotante (*preemption*).

### Configuración aplicada (`/etc/keepalived/keepalived.conf`)

El mismo script `provision/balancer.sh` despliega ambos balanceadores recibiendo su rol (`MASTER`/`BACKUP`) y prioridad (`100`/`90`) como parámetros desde el `Vagrantfile`:

```conf
vrrp_script chk_nginx {
    script "/usr/bin/pgrep nginx"
    interval 2
    weight 2
}

vrrp_instance VI_IMANOL {
    state MASTER          # BACKUP en balanceador2Imanol
    interface eth1
    virtual_router_id 51
    priority 100          # 90 en balanceador2Imanol
    advert_int 1

    authentication {
        auth_type PASS
        auth_pass ImanolHA26
    }

    virtual_ipaddress {
        192.168.56.100/24
    }

    track_script {
        chk_nginx
    }
}
```

### Comprobaciones realizadas

1. **Estado inicial (`MASTER` activo):** al consultar `ip -4 a show eth1` en ambos balanceadores, `192.168.56.100/24` figura únicamente en `balanceadorImanol`. Desde `serverNFSImanol`, las peticiones `curl -I http://192.168.56.100` alternan las respuestas entre `serverweb1Imanol` y `serverweb2Imanol`.

![IP flotante asignada inicialmente al balanceador MASTER](img/7_keepalived_master.png)

2. **Conmutación ante fallo (*Failover*):** al apagar el nodo principal mediante `vagrant halt balanceadorImanol`, `balanceador2Imanol` adquiere automáticamente la IP `192.168.56.100/24` en `eth1` y las peticiones desde `serverNFSImanol` hacia la IP flotante continúan respondiendo con normalidad.

![Conmutación de la IP flotante al balanceador BACKUP tras apagar el MASTER](img/8_keepalived_failover.png)

3. **Recuperación del nodo principal:** al arrancar de nuevo `balanceadorImanol` (`vagrant up balanceadorImanol`), al disponer de prioridad `100` frente a `90`, recupera la IP flotante `192.168.56.100/24` y `balanceador2Imanol` vuelve a estado `BACKUP`.
