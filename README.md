\# Práctica: Despliegue de WordPress en Alta Disponibilidad (4 capas) sobre pila LEMP, NFS, HAProxy y MariaDB Galera



\*\*Autor:\*\* Imanol Sánchez Polo  

\*\*Módulo:\*\* Implantación de Aplicaciones Web (2º ASIR)  



\---



\## Índice



1\. \[Introducción y arquitectura de red](#1-introducción-y-arquitectura-de-red)

2\. \[Estructura del proyecto](#2-estructura-del-proyecto)

3\. \[Aprovisionamiento paso a paso](#3-aprovisionamiento-paso-a-paso)

&#x20;  - \[3.1. Vagrantfile y variables de entorno (.env)](#31-vagrantfile-y-variables-de-entorno-env)

&#x20;  - \[3.2. Capa 4: Clúster MariaDB Galera (provision/db\_node.sh)](#32-capa-4-clúster-mariadb-galera-provisiondb\_nodesh)

&#x20;  - \[3.3. Capa 3: Balanceador de base de datos HAProxy (provision/haproxy.sh)](#33-capa-3-balanceador-de-base-de-datos-haproxy-provisionhaproxysh)

&#x20;  - \[3.4. Capa 2: Servidor NFS y PHP-FPM remoto (provision/nfs\_php.sh)](#34-capa-2-servidor-nfs-y-php-fpm-remoto-provisionnfs\_phpsh)

&#x20;  - \[3.5. Capa 2: Servidores web Nginx (provision/webserver.sh)](#35-capa-2-servidores-web-nginx-provisionwebserversh)

&#x20;  - \[3.6. Capa 1: Balanceador de carga frontal Nginx (provision/balancer.sh)](#36-capa-1-balanceador-de-carga-frontal-nginx-provisionbalancersh)

4\. \[Cómo volver a arrancar el clúster Galera tras apagar todas las máquinas](#4-cómo-volver-a-arrancar-el-clúster-galera-tras-apagar-todas-las-máquinas)

5\. \[Problemas encontrados y soluciones](#5-problemas-encontrados-y-soluciones)

6\. \[Bibliografía](#6-bibliografía)



\---



\## 1. Introducción y arquitectura de red



En esta práctica se despliega el gestor de contenidos \*\*WordPress\*\* sobre una infraestructura en \*\*alta disponibilidad (HA) de 4 capas\*\* basada en una pila \*\*LEMP\*\* (Linux, Nginx, MariaDB y PHP-FPM) utilizando \*\*Vagrant\*\* y \*\*VirtualBox\*\* sobre imágenes `debian/bookworm64`. Todo el aprovisionamiento se ejecuta de forma automatizada mediante scripts de \*\*Bash\*\* idempotentes al lanzar `vagrant up`.



\### Esquema de la infraestructura



```text

&#x20;                       \[ Equipo Anfitrión (localhost:8080) ]

&#x20;                                        │

&#x20;                                 (Port Forwarding)

&#x20;                                        ▼

&#x20;             ┌─────────────────────────────────────────────────────┐

&#x20;             │ CAPA 1: balanceadorImanol (192.168.56.10) - Nginx   │

&#x20;             └──────────────────────────┬──────────────────────────┘

&#x20;                                        │  Red interna aislada (192.168.56.0/24)

&#x20;                       ┌────────────────┴────────────────┐

&#x20;                       ▼                                 ▼

&#x20;     ┌──────────────────────────────────┐  ┌──────────────────────────────────┐

&#x20;     │ CAPA 2: serverweb1Imanol (.11)   │  │ CAPA 2: serverweb2Imanol (.12)   │

&#x20;     │ Nginx (X-Server-Name + Real-IP)  │  │ Nginx (X-Server-Name + Real-IP)  │

&#x20;     └─────────────────┬────────────────┘  └─────────────────┬────────────────┘

&#x20;                       └────────────────┬────────────────────┘

&#x20;                                        │  NFS (/var/www/wordpress) + FastCGI TCP (:9000)

&#x20;                                        ▼

&#x20;             ┌─────────────────────────────────────────────────────┐

&#x20;             │ CAPA 2: serverNFSImanol (192.168.56.13)             │

&#x20;             │ Servidor NFS (root\_squash) + PHP-FPM + WP-CLI       │

&#x20;             └──────────────────────────┬──────────────────────────┘

&#x20;                                        │  MySQL TCP (:3306)

&#x20;                                        ▼

&#x20;             ┌─────────────────────────────────────────────────────┐

&#x20;             │ CAPA 3: proxyBBDDImanol (192.168.56.20) - HAProxy   │

&#x20;             └─────────┬────────────────┬────────────────┬─────────┘

&#x20;                       │                │                │  Replicación síncrona Galera

&#x20;                       ▼                ▼                ▼

&#x20;     ┌───────────────────────┐ ┌───────────────────────┐ ┌───────────────────────┐

&#x20;     │ serverdatosImanol     │ │ serverdatos2Imanol    │ │ serverdatos3Imanol    │

&#x20;     │ (192.168.56.31)       │ │ (192.168.56.32)       │ │ (192.168.56.33)       │

&#x20;     └───────────────────────┘ └───────────────────────┘ └───────────────────────┘

&#x20;                                 CAPA 4: Clúster MariaDB Galera

```



\### Direccionamiento IP y asignación de recursos



Las capas 2, 3 y 4 están conectadas exclusivamente a una red interna de VirtualBox (`red\_interna\_imanol`, subred `192.168.56.0/24`) sin exposición al equipo anfitrión. Únicamente `balanceadorImanol` dispone de redirección de puerto (`8080 -> 80`). Para optimizar el consumo de memoria RAM en el equipo anfitrión, se asignan \*\*768 MB\*\* a cada nodo del clúster Galera y \*\*512 MB\*\* al resto de máquinas virtuales (4.864 MB en total).



| Orden | Máquina (Hostname) | Capa | Dirección IP | RAM | Puerto expuesto | Función principal |

| :---: | :--- | :--- | :--- | :---: | :---: | :--- |

| \*\*1\*\* | `serverdatosImanol` | Capa 4 (Datos) | `192.168.56.31` | 768 MB | Ninguno | Nodo 1 MariaDB Galera (inicializa el clúster) |

| \*\*2\*\* | `serverdatos2Imanol` | Capa 4 (Datos) | `192.168.56.32` | 768 MB | Ninguno | Nodo 2 MariaDB Galera |

| \*\*3\*\* | `serverdatos3Imanol` | Capa 4 (Datos) | `192.168.56.33` | 768 MB | Ninguno | Nodo 3 MariaDB Galera |

| \*\*4\*\* | `proxyBBDDImanol` | Capa 3 (Proxy BD) | `192.168.56.20` | 512 MB | Ninguno | Balanceador TCP HAProxy (`:3306`) |

| \*\*5\*\* | `serverNFSImanol` | Capa 2 (BackEnd) | `192.168.56.13` | 512 MB | Ninguno | Servidor NFS + PHP-FPM (`:9000`) + WordPress |

| \*\*6\*\* | `serverweb1Imanol` | Capa 2 (BackEnd) | `192.168.56.11` | 512 MB | Ninguno | Servidor web Nginx 1 + cliente NFS |

| \*\*7\*\* | `serverweb2Imanol` | Capa 2 (BackEnd) | `192.168.56.12` | 512 MB | Ninguno | Servidor web Nginx 2 + cliente NFS |

| \*\*8\*\* | `balanceadorImanol` | Capa 1 (Pública) | `192.168.56.10` | 512 MB | `8080 -> 80` | Balanceador frontal Nginx |



!\[Estado de las 8 máquinas y puerto expuesto únicamente en el balanceador](img/1\_estado\_maquinas.png)



\---



\## 2. Estructura del proyecto



El repositorio contiene un fichero `Vagrantfile`, un script de aprovisionamiento por cada rol funcional (reutilizando `db\_node.sh` para los tres nodos de base de datos y `webserver.sh` para los dos servidores web) y la plantilla `.env.example`:



```text

lemp-ha-imanol/

├── Vagrantfile

├── .env.example

├── .gitignore

├── README.md

├── provision/

│   ├── db\_node.sh

│   ├── haproxy.sh

│   ├── nfs\_php.sh

│   ├── webserver.sh

│   └── balancer.sh

└── img/

&#x20;   ├── 1\_estado\_maquinas.png

&#x20;   ├── 2\_nfs\_phpfpm.png

&#x20;   ├── 3\_galera\_cluster.png

&#x20;   ├── 4\_haproxy\_balanceo.png

&#x20;   ├── 5\_balanceo\_web.png

&#x20;   └── 6\_wordpress\_ha.png

```



\---



\## 3. Aprovisionamiento paso a paso



\### 3.1. Vagrantfile y variables de entorno (.env)



El `Vagrantfile` define las 8 máquinas en el orden de dependencias necesario: primero los tres nodos de datos (`serverdatosImanol`, `serverdatos2Imanol`, `serverdatos3Imanol`), a continuación el balanceador de base de datos (`proxyBBDDImanol`), después el almacenamiento y motor PHP (`serverNFSImanol`), seguidos de los dos servidores web (`serverweb1Imanol`, `serverweb2Imanol`) y finalmente el balanceador frontal (`balanceadorImanol`).



Todas las direcciones IP, nombres de base de datos, usuarios y contraseñas se centralizan en `.env` (excluido del control de versiones mediante `.gitignore`) y se documentan en `.env.example`.



\---



\### 3.2. Capa 4: Clúster MariaDB Galera (`provision/db\_node.sh`)



Este script recibe como argumentos el número de nodo (`1`, `2` o `3`) y su IP interna (`192.168.56.31`, `.32` o `.33`). Instala `mariadb-server`, `galera-4` y `rsync`, restringe `bind-address` a la IP interna de cada nodo y genera `/etc/mysql/mariadb.conf.d/60-galera.cnf`:



```ini

\[mysqld]

binlog\_format=ROW

default-storage-engine=innodb

innodb\_autoinc\_lock\_mode=2

bind-address=192.168.56.31



wsrep\_on=ON

wsrep\_provider=/usr/lib/galera/libgalera\_smm.so

wsrep\_cluster\_name="galera\_imanol"

wsrep\_cluster\_address="gcomm://192.168.56.31,192.168.56.32,192.168.56.33"

wsrep\_sst\_method=rsync



wsrep\_node\_address="192.168.56.31"

wsrep\_node\_name="serverdatosImanol"

```



\- \*\*Nodo 1:\*\* inicializa el clúster mediante `galera\_new\_cluster`, crea la base de datos `wordpress` y crea el usuario `wp\_user@'192.168.56.20'` (restringido exclusivamente a la IP de HAProxy) junto con `haproxy\_check@'192.168.56.20'` para las comprobaciones de salud.

\- \*\*Nodos 2 y 3:\*\* reinician `mariadb` y se sincronizan automáticamente con el clúster primario (`wsrep\_cluster\_size = 3`, `Primary`, `Synced`).



!\[Estado sincronizado del clúster MariaDB Galera en los tres nodos](img/3\_galera\_cluster.png)



\---



\### 3.3. Capa 3: Balanceador de base de datos HAProxy (`provision/haproxy.sh`)



Instala `haproxy` en `proxyBBDDImanol` (`192.168.56.20`) y configura un bloque `listen` en modo TCP sobre el puerto `3306` con algoritmo `roundrobin` y comprobación `mysql-check user haproxy\_check` para retirar automáticamente del balanceo cualquier nodo que deje de responder:



```haproxy

listen mariadb\_cluster

&#x20;   bind 192.168.56.20:3306

&#x20;   mode tcp

&#x20;   balance roundrobin

&#x20;   option mysql-check user haproxy\_check

&#x20;   server serverdatosImanol 192.168.56.31:3306 check inter 2000 rise 2 fall 3

&#x20;   server serverdatos2Imanol 192.168.56.32:3306 check inter 2000 rise 2 fall 3

&#x20;   server serverdatos3Imanol 192.168.56.33:3306 check inter 2000 rise 2 fall 3

```



!\[Reparto de conexiones a través de HAProxy y bloqueo de acceso directo a los nodos](img/4\_haproxy\_balanceo.png)



\---



\### 3.4. Capa 2: Servidor NFS y PHP-FPM remoto (`provision/nfs\_php.sh`)



En `serverNFSImanol` (`192.168.56.13`) se centralizan tanto los ficheros del CMS como la ejecución de PHP:



1\. \*\*PHP-FPM por TCP:\*\* configura `/etc/php/8.2/fpm/pool.d/www.conf` con `listen = 192.168.56.13:9000` y `listen.allowed\_clients = 192.168.56.11,192.168.56.12` para aceptar peticiones FastCGI únicamente desde los dos servidores web.

2\. \*\*Servidor NFS:\*\* exporta `/var/www/wordpress` en `/etc/exports` exclusivamente a las IPs de los dos servidores web con `root\_squash`:

&#x20;  ```text

&#x20;  /var/www/wordpress 192.168.56.11(rw,sync,no\_subtree\_check,root\_squash) 192.168.56.12(rw,sync,no\_subtree\_check,root\_squash)

&#x20;  ```

3\. \*\*Despliegue de WordPress con WP-CLI:\*\* descarga WordPress, genera `wp-config.php` apuntando a `192.168.56.20` (HAProxy), añade el soporte para cabeceras `HTTP\_X\_FORWARDED\_PROTO` y `HTTP\_X\_FORWARDED\_HOST` del balanceador inverso, instala el idioma `es\_ES`, activa el tema \*\*Astra\*\* y crea una entrada inicial personalizada.



!\[Montaje NFS en los servidores web y PHP-FPM escuchando por TCP en serverNFSImanol](img/2\_nfs\_phpfpm.png)



\---



\### 3.5. Capa 2: Servidores web Nginx (`provision/webserver.sh`)



El mismo script aprovisiona `serverweb1Imanol` (`192.168.56.11`) y `serverweb2Imanol` (`192.168.56.12`):



1\. Añade la entrada NFS en `/etc/fstab` (`192.168.56.13:/var/www/wordpress /var/www/wordpress nfs defaults,\_netdev 0 0`) y monta el directorio compartido.

2\. Configura Nginx para pasar las peticiones `.php` mediante `fastcgi\_pass 192.168.56.13:9000;`, incluye `add\_header X-Server-Name $hostname always;` en todas las respuestas y recupera la IP real del visitante con `set\_real\_ip\_from 192.168.56.10;` y `real\_ip\_header X-Forwarded-For;`.



\---



\### 3.6. Capa 1: Balanceador de carga frontal Nginx (`provision/balancer.sh`)



Configura `balanceadorImanol` (`192.168.56.10`) con un bloque `upstream backend\_web` hacia `192.168.56.11:80` y `192.168.56.12:80` (`max\_fails=2 fail\_timeout=5s`) y un formato de log personalizado (`balancer\_log`) en `/var/log/nginx/access.log` que registra la variable `$upstream\_addr` para auditar qué servidor atiende cada petición.



!\[Alternancia de servidores web en la cabecera X-Server-Name y registro upstream en access.log](img/5\_balanceo\_web.png)



!\[Acceso funcional a WordPress desde el equipo anfitrión en http://localhost:8080](img/6\_wordpress\_ha.png)



\---



\## 4. Cómo volver a arrancar el clúster Galera tras apagar todas las máquinas



Cuando se apagan todas las máquinas virtuales (`vagrant halt`) y se vuelven a encender (`vagrant up`), \*\*MariaDB Galera no arranca automáticamente por seguridad\*\* para evitar escenarios de \*split-brain\*, ya que ningún nodo sabe cuál contiene el último estado confirmado (\*Primary Component\*).



Para levantar de nuevo toda la infraestructura correctamente:



1\. \*\*Arrancar las máquinas virtuales:\*\*

&#x20;  ```bash

&#x20;  vagrant up

&#x20;  ```

2\. \*\*Comprobar en los tres nodos de datos cuál tiene el número de secuencia (`seqno`) más alto\*\* (o `safe\_to\_bootstrap: 1`) en el fichero `/var/lib/mysql/grastate.dat`:

&#x20;  ```bash

&#x20;  vagrant ssh serverdatosImanol -c "sudo cat /var/lib/mysql/grastate.dat"

&#x20;  vagrant ssh serverdatos2Imanol -c "sudo cat /var/lib/mysql/grastate.dat"

&#x20;  vagrant ssh serverdatos3Imanol -c "sudo cat /var/lib/mysql/grastate.dat"

&#x20;  ```

3\. \*\*Inicializar el clúster en el nodo más actualizado\*\* (por ejemplo, `serverdatosImanol`; si `safe\_to\_bootstrap` estuviera a `0` tras un apagado brusco, se cambia previamente a `1` en `/var/lib/mysql/grastate.dat`):

&#x20;  ```bash

&#x20;  vagrant ssh serverdatosImanol -c "sudo galera\_new\_cluster"

&#x20;  ```

4\. \*\*Arrancar MariaDB en los otros dos nodos\*\* para que se unan y resincronicen:

&#x20;  ```bash

&#x20;  vagrant ssh serverdatos2Imanol -c "sudo systemctl start mariadb"

&#x20;  vagrant ssh serverdatos3Imanol -c "sudo systemctl start mariadb"

&#x20;  ```

5\. \*\*Verificar que el clúster vuelve a tener tamaño 3 y estado `Primary` / `Synced`:\*\*

&#x20;  ```bash

&#x20;  vagrant ssh serverdatosImanol -c "sudo mysql -e \\"SHOW STATUS WHERE Variable\_name IN ('wsrep\_cluster\_size','wsrep\_cluster\_status','wsrep\_local\_state\_comment');\\""

&#x20;  ```



\---



\## 5. Problemas encontrados y soluciones



1\. \*\*Error de espacio en disco (`VERR\_DISK\_FULL`) al clonar las 8 máquinas virtuales:\*\* al crear varias instancias de `debian/bookworm64` simultáneamente, la unidad `C:` del equipo inicial se quedó sin espacio libre. \*\*Solución:\*\* se trasladó el entorno a un equipo con suficiente almacenamiento disponible y se ajustó la memoria de los nodos Galera a 768 MB en el `Vagrantfile`.

2\. \*\*Fallo de sincronización SST en el tercer nodo Galera (`WSREP: gcs connect failed: Operation timed out`):\*\* al levantarse `serverdatos3Imanol` inmediatamente después de `serverdatos2Imanol`, la sincronización SST mediante `rsync` entre los dos primeros nodos aún estaba en curso y el tercer nodo agotó el tiempo de espera. \*\*Solución:\*\* se incluyó explícitamente el paquete `rsync` en `provision/db\_node.sh`, se añadió una breve espera (`sleep 5`) en los nodos secundarios antes de iniciar `mariadb` y se verificó la unión completa de los tres nodos (`wsrep\_cluster\_size = 3`).

3\. \*\*Saltos de línea CRLF de Windows en `.env` y scripts Bash:\*\* al editar ficheros en Windows, los retornos de carro `\\r` provocaban errores de sintaxis al importar variables en Bash. \*\*Solución:\*\* se incorporó `sed -i 's/\\r$//' /vagrant/.env` al inicio de todos los scripts de aprovisionamiento.

4\. \*\*Redirección errónea de WordPress detrás del balanceador inverso:\*\* sin la cabecera `Host` original, WordPress redirigía al puerto interno `80` en lugar de `localhost:8080`. \*\*Solución:\*\* se configuró `proxy\_set\_header Host $http\_host;` y `proxy\_set\_header X-Forwarded-Host $http\_host;` en `balanceadorImanol`, junto con la asignación de `$\_SERVER\['HTTP\_HOST']` en `wp-config.php`.



\---



\## 6. Bibliografía



\- Documentación oficial de MariaDB Galera Cluster: https://mariadb.com/kb/en/galera-cluster/

\- Documentación oficial de HAProxy (TCP Load Balancing y `mysql-check`): https://docs.haproxy.org/

\- Documentación oficial de Nginx (`ngx\_http\_upstream\_module` y `ngx\_http\_realip\_module`): https://nginx.org/en/docs/

\- Documentación oficial de Vagrant y WP-CLI: https://developer.hashicorp.com/vagrant/docs y https://developer.wordpress.org/cli/commands/

\- \*\*Uso de herramientas de Inteligencia Artificial:\*\* se utilizó \*\*Gemini\*\* (Google) el \*\*13 de diciembre de 2026\*\* como apoyo para estructurar el `Vagrantfile` multi-máquina, redactar los scripts de aprovisionamiento Bash de las 4 capas, depurar la sincronización SST de MariaDB Galera y organizar la documentación técnica.

