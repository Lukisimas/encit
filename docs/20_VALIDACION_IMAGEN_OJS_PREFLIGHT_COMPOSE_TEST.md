# Validación de imagen OJS y preflight de Compose TEST

**Fecha:** 27 de noviembre de 2026  
**Host inspeccionado:** `pruebas` — `10.129.100.2`, VLAN 50  
**Rama documental:** `docs/storage-xitle-hostnames` (PR #1)  
**Repositorio de aplicación:** Gitea privado `encit/revista`, rama `feature/ojs-3.5-dockerfile`

## 1. Alcance y estado

Se contrastó la imagen OJS construida en el repositorio de aplicación con los manifiestos y la configuración del proxy versionados en este repositorio. La inspección del host fue de sólo lectura. No se inició OJS ni MariaDB, no se modificaron redes o proxy y no se tocaron servicios de producción.

El repositorio de aplicación contiene el commit local `c8ffebc` en `feature/ojs-3.5-dockerfile`. Ese commit todavía no se ha publicado en Gitea según el estado comunicado durante esta revisión.

## 2. Imagen OJS disponible en TEST

En el host `pruebas` se verificó la imagen local:

- Etiqueta: `encit/revista:ojs-3.5.0-6-test`.
- ID reportado por Docker: `sha256:fc6c786114056dc70319c2a04f4a26389ab80f9b85613cbba1074b6a792146c5`.
- Tamaño: 297,988,323 bytes.
- Docker Engine: 29.7.2.
- Docker Compose: 5.5.0.

Las validaciones registradas en el repositorio Gitea confirman la ausencia de `config.inc.php` en la imagen, la presencia del template oficial protegido, las siete extensiones PHP requeridas y `apache2ctl configtest` con `Syntax OK`.

Esta imagen existe localmente en TEST. No se ha confirmado su publicación en Gitea Container Registry ni existe todavía una etiqueta remota aprobada para Compose.

## 3. Redes y proxy de TEST

El proxy compartido `encit-control-platform-proxy-1` está conectado a la red externa `encit_control_edge` (bridge, `172.18.0.0/16`) con dirección `172.18.0.3`. Monta la configuración desde:

- `/srv/encit/platform/control/proxy/nginx.conf`
- `/srv/encit/platform/control/proxy/conf.d`
- `/srv/encit/platform/control/proxy/security`
- `/srv/encit/platform/control/certs`

El virtual host versionado `xitle.test.encit.unam.mx` reenvía a `http://revista-test-web:80`. Por tanto, el servicio web OJS debe conectarse a `encit_control_edge` con el alias `revista-test-web`.

**Decisión de aislamiento:** sólo el servicio web OJS necesita conectarse a la red edge. MariaDB, worker y scheduler deben permanecer únicamente en la red privada `ojs_internal`. No conectar estos servicios a las redes internas de Gitea/Jenkins ni modificar el proxy compartido durante esta fase.

## 4. Estructura de la imagen y persistencia

La inspección de la imagen confirmó:

| Ruta dentro del contenedor | Estado observado |
|---|---|
| `/var/www/html` | Raíz de OJS |
| `/var/www/html/public` | Existe e incluye `index.html` |
| `/var/www/html/cache` | Existe e incluye `_db`, `t_cache`, `t_compile` y `t_config` |
| `/var/ojs-files` | Existe, fuera del DocumentRoot |
| `/var/www/html/config.inc.php` | No existe en la imagen |
| `/var/www/html/config.TEMPLATE.inc.php` | Existe, propiedad `root:root`, modo `0640` |

En el host existen `mariadb`, `config`, `files` y `public` bajo `/srv/encit/data/revista/test`. El directorio `cache` no apareció en la inspección. Los directorios `files` y `public` estaban vacíos. No se creó ni inicializó ningún directorio durante esta validación.

Antes de montar `public` y `cache`, sembrar sus contenidos iniciales desde la imagen: un bind mount vacío oculta los archivos y subdirectorios que ya existen en la imagen. Crear el directorio persistente `cache` con propietario y permisos mínimos después de verificar el mapeo de UID/GID.

## 5. Hallazgos en los Compose versionados

La revisión de `repos/revista/deploy/testing/docker-compose.yml` encontró:

1. **Ruta de archivos privados incorrecta:** el Compose monta `OJS_FILES_DIR` en `/var/www/ojs-files`, pero la imagen y el diseño de OJS utilizan `/var/ojs-files`. El destino debe corregirse antes de ejecutar Compose.
2. **Red edge excesiva:** `worker` y `scheduler` aparecen conectados a `encit_control_edge`. Deben conectarse sólo a `ojs_internal`; únicamente `web` necesita el alias `revista-test-web` en edge.
3. **Imagen MariaDB:** el tag solicitado `mariadb:11.8.10` no está publicado en Docker Hub (respuesta `not found`). Se verificó en TEST la imagen `mariadb:11.8.9`, versión `11.8.9-MariaDB-ubu2404`, arquitectura `linux/amd64`, ID y RepoDigest `sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`. Se fija esa referencia por digest en Compose TEST y PROD para evitar el tag flotante `mariadb:11.8`. La disponibilidad de descarga de ese digest desde PROD queda pendiente de validación antes de cualquier despliegue.
4. **Etiqueta OJS obsoleta en el ejemplo de entorno:** `IMAGE_TAG` contiene un marcador de OJS 3.5.0-5, mientras que la imagen construida y validada localmente corresponde a OJS 3.5.0-6. No sustituir el marcador por una etiqueta de Registry hasta que se publique y valide una imagen remota.
5. **Precondiciones pendientes:** `config.inc.php` todavía no existe en el almacenamiento TEST y el directorio de caché no está creado. No iniciar el stack con el archivo de configuración ausente ni con los bind mounts sin inicializar.

El Compose de producción comparte el destino incorrecto `/var/www/ojs-files`; se corrige a `/var/ojs-files`, que es la ruta privada preparada por la imagen OJS. El manifiesto PROD se modifica únicamente en GitHub; no se ejecuta ni se valida contra el host PROD durante esta fase.

## 6. Estado operativo

- [x] Confirmar host TEST, rama y commit de aplicación.
- [x] Confirmar imagen OJS local y su ID.
- [x] Inspeccionar rutas y contenido inicial de la imagen.
- [x] Inspeccionar red, montajes y dirección del proxy compartido.
- [x] Revisar Compose TEST/PROD y ejemplo de entorno versionados.
- [x] Confirmar imagen MariaDB local, versión exacta, digest, arquitectura y UID/GID efectivo.
- [x] Fijar MariaDB 11.8.9 por digest en Compose TEST y PROD.
- [x] Corregir estáticamente ruta de archivos y aislamiento de red en Compose TEST.
- [x] Corregir el destino de `files_dir` en Compose PROD sin ejecutarlo.
- [ ] Crear/sembrar los directorios persistentes TEST después de validar las imágenes y permisos.
- [ ] Generar configuración TEST sin guardar secretos en Git.
- [ ] Ejecutar primero MariaDB y validar healthcheck/persistencia.
- [ ] Iniciar OJS en TEST y validar instalación, proxy y persistencia.
- [ ] Publicar la imagen OJS en Gitea Registry mediante el pipeline aprobado.

**Conclusión:** la imagen OJS 3.5.0-6 está construida y validada a nivel de imagen en TEST, pero los Compose versionados aún tienen inconsistencias de rutas y aislamiento de red, y faltan precondiciones de configuración y persistencia. No hay despliegue OJS/MariaDB y no se modificó PROD.


## 7. Validación de imagen MariaDB y UID/GID (27-nov-2026)

En el host TEST se inspeccionó la imagen MariaDB disponible localmente:

- Etiqueta: `mariadb:11.8.9`.
- ID de imagen: `sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`.
- RepoDigest local: `mariadb@sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`.
- Versión reportada por `mariadbd`: `11.8.9-MariaDB-ubu2404`.
- Usuario/grupo del proceso: `mysql`, UID/GID `999:999`.

El directorio persistente TEST `/srv/encit/data/revista/test/mariadb` tiene propietario numérico `999:999` y modo `0750`. El nombre de grupo que muestra el host (`systemd-journal`) no cambia la coincidencia numérica con el GID del contenedor. **No cambiar propietario ni permisos de este directorio por el momento.**

La inspección de almacenamiento confirmó:

| Directorio | Propietario numérico | Modo | Estado |
|---|---:|---:|---|
| `mariadb` | `999:999` | `0750` | Existe, vacío |
| `config` | `33:33` | `0750` | Existe, vacío |
| `files` | `33:33` | `0750` | Existe, vacío |
| `public` | `33:33` | `0750` | Existe, vacío |
| `cache` | — | — | No existe |

La imagen MariaDB está disponible localmente y su RepoDigest permite fijar una referencia inmutable. Se decidió usar la versión 11.8.9 porque el tag 11.8.10 no está publicado. El mismo digest queda especificado en Compose TEST y PROD para mantener una versión idéntica; falta validar su descarga desde PROD antes de cualquier despliegue.

## 8. Resultado actualizado y siguientes precondiciones

- [x] Confirmar MariaDB 11.8.9 local y registrar ID/digest.
- [x] Confirmar UID/GID MariaDB `999:999`.
- [x] Confirmar que el directorio de datos MariaDB ya coincide numéricamente con `999:999`.
- [x] Confirmar que `cache` no existe.
- [x] Decidir y fijar la referencia por digest de MariaDB 11.8.9 en Compose TEST y PROD; la descarga desde PROD sigue pendiente de validación.
- [x] Corregir el destino de `files_dir` y el aislamiento de redes en Compose.
- [ ] Crear `cache` con propietario `33:33` y modo mínimo después de validar el procedimiento.
- [ ] Inicializar `public` desde la imagen OJS antes de montar el bind mount vacío.
- [ ] Generar y revisar la configuración TEST de forma segura, sin registrar secretos.
- [ ] Validar Compose estáticamente antes de iniciar contenedores.


## 9. Decisión y cambios de Compose (27-nov-2026)

- El intento de descargar `mariadb:11.8.10` falló con `manifest not found`; no se presume que exista esa versión/tag.
- Se adopta `mariadb:11.8.9-MariaDB-ubu2404`, `linux/amd64`, RepoDigest `mariadb@sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`.
- Compose TEST y PROD fijan la imagen como `mariadb:11.8.9@sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`.
- Ambos Compose montan `OJS_FILES_DIR` en `/var/ojs-files`, fuera del DocumentRoot.
- En TEST, sólo `web` se conecta a `encit_control_edge`; `db`, `worker` y `scheduler` permanecen en `ojs_internal`.
- En PROD se conserva el aislamiento ya definido: sólo `web` se conecta a `encit_prod_edge`; `db`, `worker` y `scheduler` permanecen en `ojs_internal`.
- Estos cambios son manifiestos versionados. No se ejecutó Compose, no se descargó la imagen en PROD y no se inició ningún contenedor OJS/MariaDB.
- Pendiente: validar que PROD pueda descargar la referencia exacta por digest antes de aprobar un despliegue.


## 10. Comprobación de disponibilidad de manifiestos en TEST (27-nov-2026)

Se verificó en el host `pruebas` el repositorio local `/srv/encit/apps/revista/dev`:

- Rama: `feature/ojs-3.5-dockerfile`.
- Estado Git: limpio (`## feature/ojs-3.5-dockerfile`).
- HEAD: `c8ffebc Build hardened OJS 3.5.0-6 Docker image`.
- Docker Engine: `29.7.2`, build `a7dcaa6`.
- Docker Compose: `v5.5.0`.

No existen en ese checkout los archivos `deploy/testing/docker-compose.yml`, `deploy/testing/.env`, `deploy/testing/.env.example` ni `deploy/production/docker-compose.yml`. Esto es consistente con la separación de repositorios: el checkout Gitea `encit/revista` contiene el artefacto de aplicación OJS; los manifiestos de despliegue pertenecen al repositorio GitHub `Lukisimas/encit`, rama `docs/storage-xitle-hostnames`, PR #1.
Se volvieron a consultar los manifiestos directamente en la rama del PR. Se confirmó que TEST y PROD mantienen los destinos de volumen `/var/ojs-files`, la referencia MariaDB fijada por digest y el aislamiento de red documentado en la sección 9. El ejemplo de entorno TEST conserva `IMAGE_TAG=3.5.0-5-REPLACE_WITH_TESTED_TAG`; es un marcador pendiente y no debe usarse como etiqueta de despliegue.

**Resultado:** todavía no se ejecutó `docker compose config`. No se copiarán manifiestos a Gitea ni se crearán archivos en TEST hasta definir un procedimiento de validación que use exactamente los archivos versionados del PR y valores de entorno de prueba no secretos. No se inició ningún contenedor ni se modificó persistencia o PROD.

- [x] Confirmar rama, estado y commit del checkout Gitea en TEST.
- [x] Confirmar ausencia de manifiestos de despliegue en el checkout Gitea.
- [x] Reconsultar Compose TEST/PROD y `.env.example` en la rama del PR.
- [x] Ejecutar la validación estática de sintaxis del Compose TEST con resultado correcto.


## 11. Resultado de validación estática de Compose TEST (27-nov-2026)

Se ejecutó en el host `pruebas` la validación estática del manifiesto Compose TEST, utilizando los archivos preparados para la comprobación.

**Resultado reportado:** `Compose TEST válido sintácticamente`.

Esta comprobación confirma únicamente que el manifiesto supera la validación sintáctica realizada. No acredita la disponibilidad de las imágenes en un Registry, la resolución efectiva de variables/secretos de un entorno real, la creación de redes o volúmenes, la conectividad con MariaDB, ni el funcionamiento de OJS detrás del proxy.

La validación no inició contenedores ni modificó la persistencia. No se ejecutó ninguna acción en PROD.

**Siguientes pasos pendientes:** preparar e inicializar los directorios persistentes de TEST, generar la configuración OJS de TEST sin exponer secretos y, con autorización antes de iniciar servicios, validar primero MariaDB y después OJS y el proxy. La descarga del digest MariaDB desde PROD continúa pendiente y requiere autorización específica antes de acceder a ese host.


## 12. Revisión actual de persistencia TEST (27-nov-2026)

En una nueva inspección de sólo lectura del host `pruebas` se confirmó que actualmente no existe la ruta raíz `/srv/encit/data/revista/test`; por tanto, tampoco existen sus subdirectorios previstos `mariadb`, `config`, `files`, `public` y `cache`. No se encontró `config.inc.php` y no aparecen contenedores OJS/MariaDB en `docker ps -a`.

La imagen local `encit/revista:ojs-3.5.0-6-test` sigue presente con ID `sha256:fc6c786114056dc70319c2a04f4a26389ab80f9b85613cbba1074b6a792146c5`, tamaño 297,988,323 bytes y fecha de creación `2026-11-27T14:04:08.741685589-06:00`.

Este resultado difiere de la inspección anterior registrada en las secciones 4 y 7, donde se reportaron directorios persistentes existentes. Se conserva el resultado más reciente como estado observado; no se infiere si los directorios fueron eliminados, movidos o si la inspección anterior correspondía a otra ruta/momento. La aclaración de arquitectura y la decisión de ruta para TEST quedan registradas en la sección 13: TEST utiliza el disco único del servidor de control y no requiere un montaje independiente en `/data`.

No se crearon directorios, no se cambiaron permisos, no se generó configuración, no se inició ningún contenedor y no se modificó PROD.

- [x] Reinspeccionar la ruta de persistencia TEST y la presencia de contenedores.
- [x] Confirmar la ruta de persistencia TEST conforme a la arquitectura de disco único (véase sección 13).
- [ ] Crear la estructura de persistencia TEST con propietarios y permisos verificados.
- [ ] Sembrar `public` y preparar `cache` desde la imagen OJS.
- [ ] Generar `config.inc.php` de TEST sin guardar secretos en Git.


## 13. Aclaración de almacenamiento y ruta de persistencia TEST (27-nov-2026)

Se corrige la interpretación de la inspección anterior: **TEST no tiene dos discos**. Desde el diseño inicial, el servidor de control que aloja DEV/TEST dispone de un solo disco. El esquema de dos arreglos (SSD RAID1 y HDD RAID5 montado en `/data`) corresponde exclusivamente al servidor de producción.

La consulta de sólo lectura en `pruebas` confirmó:

- Host: `pruebas`; usuario de sesión: `administrador`.
- `/data` no existe, lo cual es esperado en este servidor y no constituye una anomalía.
- `/srv/encit` reside en el filesystem raíz: `/dev/sda1`, ext4.
- El filesystem raíz reportó 901 GB totales, 14 GB usados y 842 GB disponibles en el momento de la consulta.
**Decisión de persistencia TEST:** utilizar `/srv/encit/data/revista/test`, consistente con `repos/revista/deploy/testing/.env.example`. Los directorios de MariaDB, configuración, archivos privados, `public` y `cache` se alojarán bajo esa raíz en el único disco disponible. No se debe crear ni esperar un montaje adicional en `/data` para TEST.

Esta decisión elimina el bloqueo documental relacionado con la ausencia de `/data`. La existencia y el estado de la estructura persistente se actualizaron con una inspección posterior en la sección 14; no debe interpretarse esta decisión como evidencia de que todos los directorios estén completos o listos para el despliegue.

La desconexión SSH durante la primera consulta no produjo cambios conocidos; la consulta posterior fue de sólo lectura. No se crearon directorios, no se modificaron propietarios/permisos, no se inició ningún contenedor y no se tocó PROD.

- [x] Confirmar que TEST utiliza un solo disco y no requiere `/data`.
- [x] Confirmar que `/srv/encit` reside en el filesystem raíz `/dev/sda1`.
- [x] Definir `/srv/encit/data/revista/test` como raíz de persistencia TEST.
- [ ] Crear la estructura persistente TEST con propietarios y permisos verificados.
- [ ] Sembrar `public` y preparar `cache` desde la imagen OJS.
- [ ] Generar `config.inc.php` de TEST sin guardar secretos en Git.


## 14. Inspección de permisos y estructura persistente TEST (27-nov-2026)

Se realizó una inspección de sólo lectura en `pruebas`. El filesystem sigue siendo el disco único `/dev/sda1` montado en `/`, con 901 GB totales, 14 GB usados y 842 GB disponibles en el momento de la consulta.

La ruta existe, pero la sesión de `administrador` no puede recorrerla por los permisos del directorio padre:

| Ruta | Propietario:grupo | Modo |
|---|---|---:|
| `/srv` | `root:root` | 755 |
| `/srv/encit` | `root:root` | 755 |
| `/srv/encit/data` | `root:root` | 755 |
| `/srv/encit/data/revista` | `root:root` | 750 |
| `/srv/encit/data/revista/test` | `root:root` | 750 |
| `.../files` | `www-data:www-data` | 750 |
| `.../public` | `www-data:www-data` | 750 |
| `.../config` | `www-data:www-data` | 750 |
| `.../mariadb` | UID 999, GID 999 (nombre de grupo local: `systemd-journal`) | 750 |

La identidad local `administrador` es UID/GID `1000:1000` y pertenece a `sudo`, entre otros grupos; no pertenece a `root` ni a `www-data`. El modo `750` de `/srv/encit/data/revista` impide que el usuario sin privilegios recorra el directorio. No se instaló `getfacl` ni `setfacl`; por tanto, esta inspección no evaluó ACL extendidas.

La imagen OJS utiliza `www-data` UID/GID `33:33`; MariaDB utiliza `mysql` UID/GID `999:999`. En el host, el GID numérico 999 se resuelve al nombre local `systemd-journal`; la identidad efectiva dentro del contenedor se determina por el número UID/GID, no por el nombre mostrado por NSS en el host. No cambiar propietario/grupo de `mariadb` sin una comprobación adicional y una decisión explícita.

La estructura observada contiene `files`, `public`, `config` y `mariadb`; no se observó `cache` en el listado de primer nivel. El comando de inspección no confirmó la existencia de `config.inc.php` dentro de `config`, ni la inicialización de MariaDB. Es necesario verificar contenidos, modos y propietarios numéricos de cada ruta antes de decidir cualquier corrección.

**Estado operativo:** la estructura base existe parcialmente, pero no se considera lista para desplegar. No se modificaron permisos, propietarios, ACL ni contenidos; no se instalaron paquetes, no se inició ningún contenedor OJS/MariaDB y no se tocó PROD.

- [x] Confirmar identidad UID/GID de `www-data` (33:33) y `mysql` (999:999) en sus imágenes.
- [x] Identificar el bloqueo de recorrido en `/srv/encit/data/revista` (modo 750, root:root).
- [x] Identificar las carpetas persistentes existentes en TEST.
- [ ] Verificar contenido, propietarios numéricos y permisos de cada subdirectorio.
- [ ] Determinar el acceso administrativo mínimo sin abrir innecesariamente la ruta.
- [ ] Confirmar si existe `config.inc.php` y si MariaDB contiene datos antes de cualquier inicialización.
- [ ] Preparar cualquier cambio de permisos/propiedad para autorización explícita.

## 15. Verificación de contenido de persistencia TEST (27-nov-2026)

Se amplió la inspección de sólo lectura para determinar si las carpetas existentes contienen datos previos:

- \`/srv/encit/data/revista/test\` contiene únicamente los directorios \`config\`, \`files\`, \`public\` y \`mariadb\`; no se encontraron archivos en los niveles inspeccionados.
- \`config.inc.php\` no existe dentro de \`config\`.
- El directorio \`cache\` no existe.
- \`mariadb\` ocupa 4.0 KiB y no contiene entradas en los niveles inspeccionados; se considera sin inicialización visible, pero no se ejecutó ninguna prueba de arranque.
- \`files\`, \`public\` y \`config\` ocupan 4.0 KiB cada uno y no contienen archivos observados.
- Los propietarios numéricos siguen siendo \`33:33\` para \`config\`, \`files\` y \`public\`, y \`999:999\` para \`mariadb\`. El directorio raíz \`test\` permanece \`root:root\` con modo \`0750\`; su padre \`revista\` también es \`root:root\` \`0750\`.
- \`administrador\` es UID/GID \`1000:1000\` y no tiene permiso de recorrido directo a través de \`revista\` sin privilegios elevados. No se instalaron herramientas ACL, ni se consultaron ACL extendidas.

**Conclusión:** las carpetas de persistencia observadas están vacías a nivel de contenido visible y no hay configuración OJS creada ni datos de MariaDB visibles. La estructura todavía no está lista para iniciar servicios: falta crear \`cache\`, generar \`config.inc.php\` de TEST y resolver el acceso administrativo de forma mínima. Antes de sembrar \`public\` desde la imagen, debe definirse y ejecutar explícitamente el procedimiento de copia preservando \`www-data:33:33\` y sin ocultar los archivos originales de la imagen con un bind mount vacío.

No se cambiaron propietarios, permisos, ACL ni contenidos. No se creó \`cache\`, no se generó configuración, no se inició ningún contenedor y no se modificó PROD.

- [x] Inspeccionar contenido de \`config\`, \`files\`, \`public\` y \`mariadb\`.
- [x] Confirmar ausencia de \`config.inc.php\` y \`cache\`.
- [x] Registrar propietarios numéricos y tamaños observados.
- [ ] Definir acceso administrativo mínimo a la ruta sin ampliar permisos innecesariamente.
- [ ] Crear \`cache\` y preparar \`public\` desde la imagen OJS con autorización.
- [ ] Generar \`config.inc.php\` de TEST sin guardar secretos en Git.
- [ ] Validar Compose y, con autorización, iniciar primero MariaDB y después OJS.


## 16. Contenido inicial de `public` y `cache` en la imagen OJS (27-nov-2026)

Se inspeccionaron ambas rutas dentro de la imagen local `encit/revista:ojs-3.5.0-6-test` mediante contenedores temporales `--rm`; no se inició el servicio OJS ni se modificó el host.

Resultado observado:

| Ruta de imagen | Contenido | Propietario | Modo |
|---|---|---|---:|
| `/var/www/html/public` | `index.html` (0 bytes) | `www-data:www-data` (33:33) | archivo 0640; directorio 0750 |
| `/var/www/html/cache` | `_db`, `t_cache`, `t_compile`, `t_config` | `www-data:www-data` (33:33) | directorios 0750 |
| `/var/ojs-files` | directorio de archivos privados | `www-data:www-data` (33:33) | 0750 |

La raíz `/var/www/html` tiene modo 1777 y propietario 33:33; esto no modifica los permisos requeridos para los volúmenes dedicados.

En el host TEST, los directorios persistentes `public` y `files` existen vacíos, `cache` todavía no existe y `config` está vacío. Por tanto, antes de iniciar OJS:

1. Copiar el contenido inicial de `/var/www/html/public` de la imagen al bind mount persistente `public`, preservando propietario numérico 33:33 y modos.
2. Crear el directorio persistente `cache` con propietario 33:33 y modo 0750, y copiar sus subdirectorios iniciales desde la imagen, preservando modos y propietario.
3. Mantener `files` con propietario 33:33 y modo 0750; no necesita sembrado desde `/var/ojs-files`, que es el punto de montaje de archivos privados.
4. Mantener `mariadb` con UID/GID 999:999 y modo 0750.
5. Generar `config.inc.php` por separado, sin incluir credenciales en Git ni en la documentación.

La copia/creación anterior es un procedimiento propuesto, no una operación ya realizada. No se cambiaron permisos, propietarios ni contenidos; no se creó `cache`, no se generó `config.inc.php`, no se inició ningún contenedor OJS/MariaDB y no se modificó PROD.

- [x] Inspeccionar contenido inicial y permisos de `public` y `cache` en la imagen.- [x] Confirmar UID/GID OJS `33:33` y modos `0750` de los directorios.
- [ ] Sembrar `public` y `cache` en TEST, preservando propietario y modos, con autorización explícita.
- [ ] Generar `config.inc.php` de TEST sin secretos en Git.
- [ ] Validar Compose con los valores de entorno previstos antes de iniciar servicios.


## 17. Montajes Compose TEST y recorrido de directorios padre (27-nov-2026)

Se releyó el manifiesto `repos/revista/deploy/testing/docker-compose.yml` y su `.env.example` directamente desde esta rama del PR.

Los bind mounts definidos son:

| Variable | Origen en TEST | Destino |
|---|---|---|
| `MARIADB_DATA_DIR` | `/srv/encit/data/revista/test/mariadb` | `/var/lib/mysql` |
| `OJS_CONFIG_DIR` + `config.inc.php` | `/srv/encit/data/revista/test/config/config.inc.php` | `/var/www/html/config.inc.php` |
| `OJS_FILES_DIR` | `/srv/encit/data/revista/test/files` | `/var/ojs-files` |
| `OJS_PUBLIC_DIR` | `/srv/encit/data/revista/test/public` | `/var/www/html/public` |
| `OJS_CACHE_DIR` | `/srv/encit/data/revista/test/cache` | `/var/www/html/cache` |

El manifiesto comparte estos volúmenes entre `web`, `worker` y `scheduler`; MariaDB monta únicamente su propio directorio de datos. El ejemplo de entorno conserva `IMAGE_TAG=3.5.0-5-REPLACE_WITH_TESTED_TAG`, por lo que no es apto para iniciar el stack hasta que exista una etiqueta de imagen publicada y aprobada.

La inspección del host mostró `/srv/encit/data/revista` y su hijo `test` como `root:root`, modo `0750`. Los procesos de los contenedores usan UID/GID OJS `33:33` y MariaDB `999:999`. Los permisos de recorrido de los directorios padre también se aplican a los procesos dentro de los contenedores: un bind mount no elimina las comprobaciones DAC del filesystem del host. Por tanto, antes de iniciar los servicios hay que conceder permiso de búsqueda (execute) a los UID que correspondan en ambos directorios padre, sin conceder lectura/listado innecesario ni abrirlos a todos los usuarios.

No se ha aplicado ACL ni cambiado modo/propietario. `getfacl` y `setfacl` no están instalados en TEST, de modo que aún no se ha consultado ni configurado ACL extendida. Debe elegirse un mecanismo mínimo (preferentemente ACL nominativa para UID 33 y 999) y autorizarse antes de modificar el host. No se ha instalado ningún paquete.

No se ejecutó Compose, no se inició ningún contenedor, no se creó `cache` ni `config.inc.php`, no se copiaron archivos de la imagen y no se modificó PROD.

- [x] Releer Compose TEST y `.env.example` desde la rama del PR.
- [x] Relacionar cada variable de persistencia con su destino de montaje.
- [x] Identificar que los procesos de contenedor requieren recorrido de los directorios padre del host.
- [ ] Definir y autorizar permisos mínimos de recorrido para UID 33 y 999.
- [ ] Crear/sembrar `cache` y `public` con propietarios y modos correctos.
- [ ] Generar `config.inc.php` de TEST fuera de Git.
- [ ] Sustituir el marcador de `IMAGE_TAG` por una referencia publicada y validada antes de desplegar.


## 18. Autorización para ACL de recorrido en TEST y estado de ejecución (27-nov-2026)

El administrador autorizó aplicar en el host TEST `pruebas` un ajuste mínimo para que los procesos OJS (UID 33) y MariaDB (UID 999) puedan atravesar los directorios padre `/srv/encit/data/revista` y `/srv/encit/data/revista/test`, sin conceder permiso de listado ni modificar propietarios.

**Procedimiento autorizado, pendiente de ejecución y verificación en el host:**

1. Instalar el paquete Debian `acl`.
2. Aplicar ACL nominativas de sólo búsqueda/recorrido a ambos UID en ambos directorios:
   `setfacl -m u:33:--x,u:999:--x /srv/encit/data/revista /srv/encit/data/revista/test`.
3. Consultar las ACL efectivas con `getfacl -p` y comprobar recorrido como UID 33 y UID 999 con pruebas `test -x` sobre la ruta completa.
4. Confirmar que los permisos tradicionales y propietarios no fueron alterados y que los UID no pueden listar el contenido de los directorios padre.

**Limitación de ejecución en esta sesión:** no hay una conexión de terminal/SSH disponible para administrar el host. Por tanto, el paquete no se ha instalado, las ACL no se han aplicado y no se puede reportar una validación efectiva. La autorización del administrador queda registrada, pero no equivale a ejecución. No se modificó TEST ni PROD.

Bloque propuesto para ejecutar directamente en `pruebas`:

```bash
set -euo pipefail

sudo apt-get update
sudo apt-get install -y acl

sudo setfacl -m u:33:--x,u:999:--x \
  /srv/encit/data/revista \
  /srv/encit/data/revista/test

echo "========== ACL =========="
sudo getfacl -p \
  /srv/encit/data/revista \
  /srv/encit/data/revista/test

echo "========== RECORRIDO OJS (UID 33) =========="
sudo setpriv --reuid=33 --regid=33 --clear-groups \
  sh -c 'test -x /srv/encit/data/revista && test -x /srv/encit/data/revista/test && echo OK'

echo "========== RECORRIDO MARIADB (UID 999) =========="
sudo setpriv --reuid=999 --regid=999 --clear-groups \
  sh -c 'test -x /srv/encit/data/revista && test -x /srv/encit/data/revista/test && echo OK'

echo "========== LISTADO DENEGADO =========="
if sudo setpriv --reuid=33 --regid=33 --clear-groups \
  sh -c 'ls /srv/encit/data/revista >/dev/null 2>&1'; then
  echo "ERROR: UID 33 puede listar revista"
  exit 1
else
  echo "OK: UID 33 no puede listar revista"
fi

if sudo setpriv --reuid=999 --regid=999 --clear-groups \
  sh -c 'ls /srv/encit/data/revista/test >/dev/null 2>&1'; then
  echo "ERROR: UID 999 puede listar test"
  exit 1
else
  echo "OK: UID 999 no puede listar test"
fi
```

Nota: la prueba de listado denegado valida que la ACL `--x` no haya otorgado lectura. Si una ACL previa o un permiso adicional permite listar, detenerse y revisar antes de continuar; no ampliar ni sustituir permisos automáticamente.

- [x] Obtener autorización explícita para instalar `acl` y aplicar ACL mínimas en TEST.
- [ ] Instalar `acl` en TEST.
- [ ] Aplicar ACL nominativas de sólo recorrido a UID 33 y 999.
- [ ] Verificar ACL, recorrido y ausencia de permiso de listado.
- [ ] Registrar resultado real de ejecución en esta sección antes de preparar la siembra de `public` y `cache`.

## 19. Resultado de aplicación y validación de ACL en TEST (27-nov-2026)

El administrador ejecutó el procedimiento autorizado en el host `pruebas` y compartió la salida de `getfacl` y de las pruebas de acceso. El resultado fue satisfactorio:

- En `/srv/encit/data/revista` y `/srv/encit/data/revista/test` aparecen entradas nominativas `user:www-data:--x` (UID 33) y `user:999:--x` (UID 999).
- La máscara ACL mostrada es `r-x`; no amplía los permisos efectivos de las entradas nominativas, que permanecen en `--x`.
- La prueba de recorrido como UID 33 terminó en `OK`.
- La prueba de recorrido como UID 999 terminó en `OK`.
- La prueba de listado confirmó que UID 33 no puede listar `/srv/encit/data/revista` y que UID 999 no puede listar `/srv/encit/data/revista/test`.

La salida confirma que ambos procesos pueden atravesar los directorios padre sin recibir permiso de lectura/listado mediante estas ACL. Los propietarios siguen siendo `root:root`; no se reportó cambio de propietarios ni de modos tradicionales. La salida compartida no incluyó el registro de `apt-get`, por lo que se documenta la disponibilidad funcional de `getfacl` y las ACL observadas, sin atribuir detalles adicionales al proceso de instalación del paquete.

**Alcance:** esta validación se limita a las ACL y al recorrido de los dos directorios indicados. No valida todavía los permisos/contenidos de los bind mounts internos, el arranque de OJS/MariaDB ni el Compose completo. No se ha sembrado `public` ni `cache`, no se ha generado `config.inc.php`, no se ha iniciado el stack y no se ha modificado PROD.

- [x] Observar ACL nominativas para UID 33 y UID 999 en ambos directorios padre.
- [x] Validar recorrido de la ruta como UID 33.
- [x] Validar recorrido de la ruta como UID 999.
- [x] Confirmar denegación de listado en las rutas comprobadas.
- [ ] Sembrar `public` y `cache` en TEST, con autorización explícita.
- [ ] Generar `config.inc.php` de TEST fuera de Git.
- [ ] Validar Compose con los valores de entorno previstos antes de iniciar servicios.


## 20. Autorización para sembrar `public` y `cache` en TEST (27-nov-2026)

El administrador autorizó preparar los directorios persistentes `public` y `cache` de OJS en el host TEST `pruebas`, tomando como origen el contenido incluido en la imagen local `encit/revista:ojs-3.5.0-6-test`.

**Alcance autorizado:**
- Copiar `/var/www/html/public` y `/var/www/html/cache` desde la imagen a `/srv/encit/data/revista/test/public` y `/srv/encit/data/revista/test/cache`.
- Preservar propietarios/grupos numéricos y modos mediante archivo tar.
- Verificar propietario, modo y contenido resultante.

**Guardas del procedimiento:** antes de copiar, comprobar que `public` existe y está vacío, y que `cache` todavía no existe. Si alguna condición no se cumple, detenerse sin sobrescribir ni borrar datos. La extracción conserva UID/GID numéricos y modos del contenido de la imagen. La ejecución se realiza en TEST por el administrador; esta sesión no dispone de acceso SSH al host.

**No incluido en esta autorización:** crear o modificar `config.inc.php`, iniciar Compose o contenedores, publicar la imagen, modificar PROD o cambiar otros directorios persistentes.

**Estado:** autorizado; procedimiento entregado para ejecución. La siembra y su validación efectiva quedan pendientes de la salida del host.

- [x] Obtener autorización explícita para sembrar `public` y `cache` en TEST.
- [ ] Confirmar guardas de directorios vacíos/ausentes.
- [ ] Copiar contenido inicial preservando UID/GID y modos.
- [ ] Verificar resultado en TEST.

## 21. Siembra y validación de `public` y `cache` en TEST (27-nov-2026)

El administrador ejecutó en el host `pruebas` la copia autorizada desde la imagen local `encit/revista:ojs-3.5.0-6-test`. La prevalidación confirmó el ID de imagen `sha256:fc6c786114056dc70319c2a04f4a26389ab80f9b85613cbba1074b6a792146c5`, que `public` existía vacío y que `cache` no existía antes de la extracción.

La operación utilizó un contenedor temporal con `tar` para exportar `/var/www/html/public` y `/var/www/html/cache`, y extrajo el archivo en el host con `tar --numeric-owner -xpf`. El comando terminó sin error y las comprobaciones posteriores reportaron:

| Ruta persistente TEST | Propietario numérico | Modo | Contenido verificado |
|---|---:|---:|---|
| `/srv/encit/data/revista/test/public` | `33:33` | `0750` | `index.html`, propietario `www-data:www-data`, modo `0640` |
| `/srv/encit/data/revista/test/cache` | `33:33` | `0750` | `_db`, `t_cache`, `t_compile`, `t_config`; todos directorios `0750`, propietario `www-data:www-data` |

La validación final del administrador comprobó explícitamente que ambos directorios raíz conservan UID/GID `33:33` y modo `0750`. El listado recursivo confirmó el contenido inicial esperado. La operación no requirió modificar propietarios ni modos después de la extracción.

**Resultado:** siembra de `public` y `cache` completada y verificada en TEST. Queda resuelta esta precondición de persistencia para los bind mounts OJS.

**Límites y estado restante:** esta operación no creó ni modificó `config.inc.php`, no inició Compose ni contenedores OJS/MariaDB, no publicó la imagen en Registry, no sustituyó el marcador de `IMAGE_TAG` y no modificó PROD. Antes de iniciar servicios todavía deben prepararse y validar la configuración privada de TEST, confirmar una referencia de imagen publicada/validada y completar el preflight de Compose.

- [x] Confirmar que `public` existía vacío y `cache` no existía antes de copiar.
- [x] Copiar ambos directorios desde la imagen OJS preservando UID/GID numéricos y modos.
- [x] Verificar `public` con propietario `33:33`, modo `0750` y archivo `index.html` modo `0640`.
- [x] Verificar `cache` con propietario `33:33`, modo `0750` y los cuatro subdirectorios esperados modo `0750`.
- [ ] Generar y validar `config.inc.php` de TEST fuera de Git.
- [ ] Confirmar/publicar una referencia inmutable de la imagen OJS antes de Compose.
- [ ] Validar Compose y obtener autorización independiente antes de iniciar servicios.


## 22. Inspección estática de herramientas CLI de OJS (27-nov-2026)

Se inspeccionaron, dentro de la imagen local `encit/revista:ojs-3.5.0-6-test`, las herramientas CLI de PKP/OJS para determinar cómo ejecutar el procesamiento de colas y las tareas programadas. La inspección fue de sólo lectura; no se creó configuración ni se inició ningún servicio.

### Resultado de ejecución inicial

Se intentó consultar la ayuda de:

- `lib/pkp/tools/jobs.php`
- `lib/pkp/tools/scheduler.php`

Ambos archivos existen en la imagen. Sin embargo, la ejecución terminó con `Cannot read configuration file /var/www/html/config.inc.php`, porque dicho archivo todavía no existe. Este resultado es una dependencia de configuración esperada y no demuestra un defecto de la imagen ni de las herramientas CLI.

### Comportamiento confirmado por inspección del código

- `php lib/pkp/tools/jobs.php work` inicia el worker daemon de colas. Lee la conexión y la cola desde `[queues]` y admite parámetros para nombre, backoff, memoria, timeout, sleep, intentos, máximo de trabajos y tiempo máximo.
- `php lib/pkp/tools/scheduler.php work` inicia el modo daemon del scheduler. El proceso espera el cambio de minuto y lanza la operación `run` una vez por minuto.
- `php lib/pkp/tools/scheduler.php run` procesa las tareas programadas que estén vencidas.
- Tanto el worker como el scheduler comprueban el modo mantenimiento y `[general] sandbox`. Si `sandbox = On`, ambos se niegan a procesar trabajos/tareas y muestran un mensaje de error.
- `[queues] job_runner = On` habilita el procesamiento integrado de trabajos al final de solicitudes web.
- `[schedule] task_runner = On` habilita el scheduler integrado al final de solicitudes web.
- `[queues] process_jobs_at_task_scheduler` controla si las tareas programadas procesan también trabajos de la cola; su valor predeterminado en la plantilla es `Off`.

### Decisiones para el diseño de servicios

Para una arquitectura con procesos externos dedicados, la configuración deberá considerar:

- `job_runner = Off`, para evitar que las solicitudes web procesen trabajos además del worker daemon.
- `task_runner = Off`, para evitar ejecutar el scheduler integrado en cada ciclo de solicitudes web.
- Mantener `process_jobs_at_task_scheduler = Off` si el worker dedicado es el único consumidor de la cola; cambiarlo sólo si se decide explícitamente que el scheduler también procese trabajos.
- No usar `sandbox = On` durante las pruebas funcionales de worker y scheduler: el código inspeccionado impide que ambos procesen mientras ese modo esté activo. La política de sandbox de TEST debe ajustarse antes de esas pruebas, sin confundirla con el aislamiento de red y credenciales del entorno.

Los comandos anteriores son los puntos de entrada identificados en el código; todavía no se han ejecutado satisfactoriamente porque falta `config.inc.php`. No se ha validado el comportamiento de los procesos contra una base de datos real.

### Estado y límites

No se generó `config.inc.php`, no se creó el generador, no se inició Compose ni contenedores OJS/MariaDB, no se modificaron directorios persistentes, no se publicaron imágenes y no se realizó ninguna operación en PROD. La preparación de los archivos `.env.example` y `deploy/README.md` pertenece al repositorio Gitea `encit/revista`, rama `feature/ojs-3.5-dockerfile`; no se copia esa implementación al repositorio de infraestructura.

- [x] Confirmar que existen los scripts CLI de jobs y scheduler en la imagen.
- [x] Identificar los modos `work` y `run` y sus funciones mediante inspección estática.
- [x] Confirmar que el modo sandbox bloquea el worker y el scheduler.
- [x] Identificar los ejecutores integrados `job_runner` y `task_runner`.
- [ ] Generar y validar `config.inc.php` de TEST fuera de Git.
- [ ] Ejecutar y validar worker/scheduler con configuración y base de datos funcionales.
- [ ] Validar Compose y obtener autorización independiente antes de iniciar servicios.

## 23. Decisión de sandbox para TEST y ejecución de procesos externos (27-nov-2026)

El administrador confirmó que el entorno TEST debe operar con `sandbox = Off` para permitir la validación funcional de los procesos CLI dedicados de OJS identificados en la sección 22.

La decisión se basa en el comportamiento comprobado del código de OJS 3.5.0-6: tanto `jobs.php work` como `scheduler.php work` se niegan a procesar trabajos/tareas cuando `general.sandbox` está activado. Por tanto, mantener `sandbox = On` sería incompatible con el objetivo de probar esos procesos.

**Configuración acordada para TEST:**
- `[general] sandbox = Off`.
- `[queues] job_runner = Off`, para que las solicitudes web no ejecuten también el procesador integrado.
- `[schedule] task_runner = Off`, para delegar las tareas programadas al scheduler externo.
- `[queues] process_jobs_at_task_scheduler = Off`, manteniendo al worker dedicado como consumidor de la cola y evitando que el scheduler procese trabajos en paralelo.
- El worker dedicado se ejecutará mediante `php lib/pkp/tools/jobs.php work`.
- El scheduler dedicado se ejecutará mediante `php lib/pkp/tools/scheduler.php work`.

**Control de integraciones externas:** al desactivar sandbox, TEST ya no cuenta con esa barrera de OJS frente a interacciones con sistemas externos. El correo de TEST deberá configurarse explícitamente hacia Mailpit (SMTP interno, puerto 1025) y no hacia servidores SMTP reales. Cualquier otra integración externa deberá permanecer sin configurar o bloqueada durante las pruebas, salvo autorización específica.

La variable `OJS_SANDBOX` del ejemplo de entorno TEST debe cambiar a `Off` para reflejar esta decisión. La plantilla de PROD permanece independiente y no se modifica con esta decisión.

**Estado actualizado:** el administrador confirmó que `OJS_SANDBOX=Off` ya está aplicado en `deploy/testing/.env.example` del checkout local de Gitea. La rama observada es `feature/ojs-3.5-dockerfile`, HEAD `c8ffebc`; Git reporta `?? deploy/`, por lo que los archivos de despliegue siguen sin seguimiento y no se ha confirmado commit ni push en Gitea. El cambio queda aplicado en el árbol de trabajo local, no publicado.

No se ha generado `config.inc.php`, no se ha iniciado Compose ni contenedores, no se ha probado worker/scheduler contra una base de datos y no se ha modificado PROD.

- [x] Aprobar `sandbox = Off` para TEST con el fin de validar worker y scheduler.
- [x] Definir el worker dedicado como consumidor de la cola.
- [x] Definir scheduler externo sin procesamiento de cola integrado.
- [x] Establecer Mailpit como destino SMTP de TEST y excluir SMTP real.
- [x] Aplicar `OJS_SANDBOX=Off` en el ejemplo TEST del árbol de trabajo Gitea (pendiente de seguimiento/commit).
- [ ] Generar y validar `config.inc.php` de TEST fuera de Git.
- [ ] Ejecutar y validar worker/scheduler con configuración y base de datos funcionales.

## 24. Inspección de secretos OJS y política del generador de configuración (27-nov-2026)

Se inspeccionó el template oficial `config.TEMPLATE.inc.php` y el código fuente incluido en la imagen local `encit/revista:ojs-3.5.0-6-test`. La inspección fue estática y de sólo lectura.

### Formato de los secretos

- `[general] app_key`: `PKP\\core\\PKPAppKey::generate()` genera una clave con formato `base64:` seguido de Base64 de una clave criptográfica. El cifrado predeterminado es `aes-256-cbc`, que requiere 32 bytes. El generador externo podrá reproducir el algoritmo oficial mediante 32 bytes obtenidos con un CSPRNG y codificación Base64, conservando el prefijo `base64:`.
- `[security] salt`: se utiliza como clave de `hash_hmac` para generar hashes de restablecimiento de contraseña. No se encontró una restricción de formato en el uso inspeccionado. Se propone un valor aleatorio independiente de 32 bytes representado como 64 caracteres hexadecimales.
- `[security] api_key_secret`: se utiliza como secreto de JWT con algoritmo HS256 para firmar y validar tokens de API. Se propone un valor aleatorio independiente de 32 bytes representado como 64 caracteres hexadecimales.

Los valores deberán generarse con un generador criptográficamente seguro, ser únicos por entorno, mantenerse persistentes y no imprimirse en consola ni incorporarse a Git. La longitud/formato propuestos para `salt` y `api_key_secret` son decisiones de implementación basadas en los usos inspeccionados; no se afirma que OJS exija exclusivamente esa representación.

### Política de creación y protección

El administrador aprobó que el generador se niegue a sobrescribir un `config.inc.php` existente. La implementación deberá fallar sin modificarlo, evitando reemplazar claves o configuración de una instalación ya inicializada. Se acordó además que el proceso:

1. Lea la imagen desde la variable `IMAGE` del entorno, sin usar etiquetas placeholder.
2. Obtenga el template oficial `/var/www/html/config.TEMPLATE.inc.php` de esa imagen.
3. Modifique únicamente las directivas acordadas y preserve el resto del template, incluidos comentarios.
4. Valide variables, rutas y precondiciones antes de escribir.
5. Genere secretos independientes sin mostrarlos.
6. Cree el archivo de forma exclusiva y atómica, usando un temporal en el mismo directorio y sin reemplazar un destino existente.

### Implementación y revisión estática del generador (27-nov-2026)

El administrador implementó en el checkout local de Gitea `encit/revista`, rama `feature/ojs-3.5-dockerfile`, el archivo `deploy/scripts/generate-config.sh`. La salida de Git continúa mostrando `?? deploy/`: el directorio y sus archivos todavía no están seguidos por Git y no se ha confirmado commit ni push en Gitea.

Se revisó el contenido completo del script y se ejecutaron las siguientes validaciones, con resultados reportados por el administrador:

- `bash -n deploy/scripts/generate-config.sh`: correcto.
- Extracción del bloque Python incrustado y `python3 -m py_compile`: correcto.
- La referencia de imagen `encit/revista:ojs-3.5.0-6-test` queda admitida por la expresión regular de `IMAGE`.
- La ruta del host `OJS_FILES_DIR` se valida como directorio existente, pero la configuración de OJS utiliza la ruta interna `/var/ojs-files`, que es el destino previsto del volumen Docker.
- `OJS_PUBLIC_DIR` se valida como directorio existente y `public_files_dir` conserva el valor relativo `public`.
- El script exige ejecución como root, comprueba que `config.inc.php` no exista, crea un temporal en el mismo directorio, aplica propietario numérico `33:33` y modo `0640`, y publica con `os.link` para no reemplazar un destino existente.
- Se comprobó que el template de la imagen contiene las directivas requeridas, incluidas las líneas SMTP comentadas que el script activa y configura.
- Los directorios `files`, `public` y `config` de TEST se observaron con propietario `33:33` y modo `0750`. Las ACL de los directorios padre restringen el acceso de otros usuarios; el usuario de sesión `administrador` no puede inspeccionar directamente la ruta sin privilegios.

El generador configura SMTP sin autenticación, acorde con Mailpit en TEST (`mailpit:1025`). Aunque el ejemplo de entorno contiene `SMTP_USER` y `SMTP_PASSWORD`, el script no utiliza esas variables; deben permanecer vacías para esta configuración. La autenticación SMTP no está implementada por este generador.

### Estado y límites

La revisión anterior confirma sintaxis y correspondencia estática con el template, pero **no equivale a una prueba de ejecución del generador**. No se ha ejecutado `generate-config.sh`, no se ha creado `config.inc.php`, no se han generado secretos, no se ha iniciado Compose ni contenedores OJS/MariaDB, no se han modificado ACL o permisos y no se ha realizado ninguna operación en PROD.

- [x] Inspeccionar el generador oficial de `app_key` y confirmar el cifrado predeterminado.
- [x] Identificar el uso de `salt` en HMAC para recuperación de contraseñas.
- [x] Identificar el uso de `api_key_secret` para JWT HS256.
- [x] Aprobar la política de no sobrescritura de `config.inc.php`.
- [x] Implementar `deploy/scripts/generate-config.sh` en el árbol de trabajo local de Gitea (sin commit/push).
- [x] Validar sintaxis Bash y Python del script.
- [x] Revisar estáticamente las guardas, directivas del template, rutas y escritura exclusiva.
- [x] Ejecutar una prueba controlada del generador en TEST con autorización y validar el archivo sin revelar secretos.
- [ ] Incorporar los artefactos `deploy/` al seguimiento Git y publicarlos en Gitea mediante el flujo autorizado.
- [ ] Generar `config.inc.php` de TEST fuera de Git, sólo después de la prueba controlada y autorización expresa.


## 25. Primera ejecución controlada del generador: directiva duplicada (27-nov-2026)

El administrador ejecutó en el host TEST `pruebas` la prueba controlada de `deploy/scripts/generate-config.sh`, usando un directorio temporal y valores ficticios. La precondición reportó que la imagen local y los directorios de referencia estaban disponibles. La ejecución se detuvo con el error:

```text
ERROR: directiva duplicada: [general] time_zone.
```

La inspección posterior del template oficial incluido en `encit/revista:ojs-3.5.0-6-test` confirmó que `[general]` ya contiene la directiva activa `time_zone = "UTC"` (línea 63 del template observado). Por tanto, el generador no debe insertar una segunda directiva: debe actualizar la existente preservando el resto del template. La salida compartida no incluyó el fragmento del generador que realiza la sustitución; la corrección concreta queda pendiente de revisar ese bloque.

**Resultado y alcance:** la prueba no fue satisfactoria. No se considera validado el generador y no se generó una configuración válida. El procedimiento de prueba utilizaba un directorio temporal con datos ficticios; no se reportó modificación de la configuración persistente TEST, inicio de OJS/MariaDB ni operación en PROD. La conexión SSH se cerró después del error.

- [x] Confirmar disponibilidad de imagen y directorios de referencia para la prueba.
- [x] Registrar el error de directiva duplicada en `[general] time_zone`.
- [x] Confirmar que el template oficial ya contiene `time_zone = "UTC"`.
- [ ] Revisar el bloque del generador que actualiza las directivas de `[general]`.
- [ ] Corregir la actualización de `time_zone` sin duplicar la directiva.
- [ ] Repetir la prueba controlada y validar todas las propiedades del archivo temporal.
- [ ] Generar `config.inc.php` persistente de TEST sólo con autorización expresa posterior.


## 26. Corrección y validación satisfactoria del generador (27-nov-2026)

Después de la primera ejecución fallida registrada en la sección 25, se corrigió el bloque Python de `deploy/scripts/generate-config.sh` en el checkout local de Gitea `encit/revista`, rama `feature/ojs-3.5-dockerfile`.

### Correcciones aplicadas

1. La búsqueda de directivas distingue coincidencias activas y comentadas. Si existe una directiva activa, se actualiza esa línea y se conserva la muestra comentada; si sólo existe una línea comentada, se activa y configura. Los duplicados activos continúan provocando un error.
2. Se inicializa explícitamente `lines = content.splitlines(keepends=True)` después de leer el template, conservando los finales de línea antes de recorrer y reconstruir el contenido. Esta inicialización corrigió el `NameError: name 'lines' is not defined` encontrado en la primera repetición de la prueba.

El administrador reportó `bash -n` correcto y verificó que la inicialización de `lines` aparece una sola vez y antes del recorrido y la concatenación.

### Prueba controlada final

La prueba se ejecutó en TEST con la imagen local `encit/revista:ojs-3.5.0-6-test`, un directorio temporal y valores ficticios de base de datos. No se utilizó la ruta persistente de configuración OJS.

El generador terminó con los mensajes:

- `OK: config.inc.php creado de forma exclusiva.`
- `OK: template oficial preservado con directivas acordadas.`
- `OK: secretos generados sin mostrarlos.`
- `OK: installed=Off; sandbox=Off; ejecutores integrados desactivados.`

Las comprobaciones del archivo temporal confirmaron:

- Cabecera de protección del template preservada.
- `installed=Off`, `sandbox=Off` y `time_zone=America/Mexico_City`, con una sola directiva activa `time_zone`.
- URL de TEST y base de datos ficticia.
- `files_dir="/var/ojs-files"` y `public_files_dir="public"`.
- `force_ssl=On`, SMTP configurado hacia `mailpit:1025`, worker y scheduler integrados desactivados.
- `app_key` Base64 decodifica a 32 bytes; `salt` y `api_key_secret` tienen 64 caracteres hexadecimales y son distintos.
- Propietario numérico `33:33`, modo `0640` y lectura efectiva por el usuario `www-data`.
- Un segundo intento rechazó la existencia de `config.inc.php`; el SHA-256 del archivo permaneció idéntico, confirmando que no se sobrescribió.

Durante la prueba de lectura se ajustó el permiso de recorrido del directorio temporal de prueba a `0711`. El archivo conservó `33:33` y `0640`; el ajuste no se aplicó a la persistencia de OJS.

**Resultado:** prueba controlada satisfactoria. Queda validado el comportamiento de generación, permisos, lectura y no sobrescritura del generador con la imagen y valores de prueba observados.

### Límites y estado operativo

La prueba generó únicamente un archivo temporal, eliminado al finalizar el procedimiento. No se creó `config.inc.php` en `/srv/encit/data/revista/test/config`, no se inició Compose ni ningún contenedor OJS/MariaDB, no se publicaron artefactos en Gitea y no se modificó PROD. La configuración persistente de TEST sigue pendiente de autorización expresa independiente.

- [x] Corregir la selección de directivas activas/comentadas y la inicialización de `lines`.
- [x] Repetir la prueba controlada con valores ficticios.
- [x] Validar contenido, formato de secretos, propietario, modo y lectura por `www-data`.
- [x] Verificar rechazo de sobrescritura y conservación del archivo.
- [ ] Generar `config.inc.php` persistente de TEST sólo con autorización expresa posterior.
- [ ] Validar Compose y obtener autorización independiente antes de iniciar servicios.


## 27. Preparación del entorno privado TEST: bloqueo de sudoedit (27-nov-2026)

Durante la preparación del archivo privado `deploy/testing/.env` en el host `pruebas`, el preflight anterior había confirmado que el archivo no existía o no era legible. Se ejecutó la copia de `.env.example` con `sudo install -m 600` y, a continuación, se intentó abrir el destino con `sudoedit`.

La edición no llegó a iniciarse: `sudoedit` rechazó la ruta con el mensaje `editing files in a writable directory is not permitted`. La sesión SSH se cerró después del error. Esta protección impide que `sudoedit` edite directamente archivos situados en un directorio modificable por el usuario invocador.

**Estado:** no se ha confirmado todavía si `deploy/testing/.env` quedó creado por el paso `install`, ni se han configurado o validado las credenciales reales. No se debe asumir que el archivo está listo. El siguiente paso es inspeccionar únicamente su existencia, propietario y modo; si no existe, preparar el contenido en un archivo temporal privado propiedad del usuario, editarlo sin privilegios y copiarlo al destino con permisos `0600` sólo después de comprobar que el destino no existe. No imprimir ni incorporar el contenido del `.env` a Git.

El error no ejecutó `generate-config.sh`, no creó ni modificó `config.inc.php`, no inició Compose ni contenedores OJS/MariaDB y no modificó PROD.

- [x] Registrar el rechazo de `sudoedit` y la causa indicada por la herramienta.
- [ ] Inspeccionar existencia, propietario y modo de `deploy/testing/.env` sin mostrar su contenido.
- [ ] Completar el archivo privado TEST con credenciales independientes y validar sus variables sin revelarlas.
- [ ] Generar `config.inc.php` persistente únicamente después de superar el preflight y con autorización expresa.

## 28. Generación y validación de configuración persistente OJS TEST (30-nov-2026)

Se completó la preparación del entorno privado TEST en el host `pruebas` y se generó la configuración persistente de OJS mediante `deploy/scripts/generate-config.sh`.

### Archivo privado de entorno

La inspección confirmó que `deploy/testing/.env` existe con propietario `root:root` y modo `0600`. La edición se completó mediante un archivo temporal privado, sin mostrar ni registrar los valores secretos. La validación previa reportó:

- Variables requeridas presentes y valores no secretos correspondientes al entorno TEST.
- Credenciales de MariaDB presentes, independientes y no mostradas.
- `SMTP_USER` y `SMTP_PASSWORD` vacías, acorde con el uso de Mailpit sin autenticación.
- Instalación final del archivo con propietario `root:root` y modo `0600`.

No se incorporó el contenido del archivo `.env` ni credenciales a este repositorio.

### Preflight de generación

El preflight de sólo lectura terminó con resultado satisfactorio. Confirmó:

- Generador ejecutable y archivo `.env` legible.
- Propietario y modo del `.env`: `root:root`, `0600`.
- Directorios persistentes `config`, `files` y `public` existentes.
- Directorio `config` con propietario numérico `33:33` y modo `0750`.
- Ausencia previa de `config.inc.php`.
- Variables TEST correctas, credenciales presentes e independientes, sin imprimir secretos.
- Imagen local disponible: `encit/revista:ojs-3.5.0-6-test`.

El preflight no creó ni modificó archivos y no inició contenedores.

### Generación persistente

Con la autorización expresa para este paso, se ejecutó el generador sobre `deploy/testing/.env`. La herramienta reportó creación exclusiva de `config.inc.php`, preservación del template oficial, generación de secretos sin mostrarlos y aplicación de las directivas acordadas: `installed=Off`, `sandbox=Off` y ejecutores integrados desactivados.

La verificación posterior en el host confirmó:

- Ruta: `/srv/encit/data/revista/test/config/config.inc.php`.
- Propietario numérico: `33:33`; modo: `0640`.
- Lectura efectiva por `www-data`.
- Directivas TEST verificadas: URL HTTPS, zona horaria `America/Mexico_City`, `force_ssl=On`, `files_dir=/var/ojs-files`, `public_files_dir=public` y SMTP hacia `mailpit:1025`.
- `installed=Off`, `sandbox=Off`, `job_runner=Off`, `process_jobs_at_task_scheduler=Off` y `task_runner=Off`.
- Credenciales de base de datos presentes, sin mostrarlas.
- `app_key` Base64 válida de 32 bytes; `salt` y `api_key_secret` con formato hexadecimal de 64 caracteres y valores distintos.
- No quedaron archivos temporales del generador.

SHA-256 del archivo persistente verificado:

```text
41850190641b840b49df1394bf42c04d63e575d57df8f146034ab12f9576bf5b
```

### Corrección del estado registrado en la sección 27

La inspección posterior confirmó que el archivo `.env` sí había sido creado por `sudo install`; el rechazo de `sudoedit` no lo eliminó. Posteriormente se completó la edición segura y se validó el archivo privado, por lo que quedan satisfechas las comprobaciones pendientes de la sección 27 relativas a existencia, propietario, modo y variables.

### Límites y estado operativo

La generación y validación de la configuración persistente quedaron completadas. **No se ejecutó Compose, no se inició ningún contenedor OJS/MariaDB, no se publicó la imagen en un Registry y no se modificó PROD.** La autorización utilizada cubrió exclusivamente la generación de `config.inc.php`; cualquier inicio de servicios requiere autorización independiente y validaciones previas adicionales.

- [x] Confirmar existencia, propietario y modo del `.env` privado.
- [x] Completar y validar las variables TEST sin revelar credenciales.
- [x] Ejecutar el preflight sin modificar archivos ni iniciar contenedores.
- [x] Generar `config.inc.php` persistente de forma exclusiva.
- [x] Verificar propietario, modo, lectura por `www-data`, directivas, secretos y ausencia de temporales.
- [ ] Resolver y validar la conectividad SMTP de worker/scheduler con Mailpit dentro del diseño de redes antes de Compose.
- [ ] Validar Compose y obtener autorización independiente antes de iniciar servicios.

## 29. Red interna OJS TEST y conectividad SMTP con Mailpit (30-nov-2026)

Se creó en el host TEST `pruebas` la red Docker dedicada `ojs_internal` y se conectó a ella el contenedor Mailpit existente, sin recrearlo ni reiniciarlo.

### Estado previo observado

La inspección de sólo lectura mostró que:

- `encit_control_edge` era la única red conectada a `encit-control-platform-mailpit-1`.
- Mailpit estaba en ejecución con la imagen `axllent/mailpit:v1.30.6`.
- La red `ojs_internal` todavía no existía.

### Cambio aplicado y validación

Se creó `ojs_internal` con driver `bridge` y la opción `--internal`. La inspección posterior confirmó `Internal=true`.

Se conectó el contenedor Mailpit a esa red con el alias DNS `mailpit`. La validación reportada por el administrador confirmó:

- En `encit_control_edge`: IP `172.18.0.2`; alias de servicio `mailpit` conservado.
- En `ojs_internal`: IP `172.22.0.2`; alias `mailpit`.
- Estado del contenedor: `running`; imagen sin cambios.

El cambio permite que los servicios OJS conectados a `ojs_internal` resuelvan `mailpit` y utilicen el SMTP de Mailpit en el puerto TCP `1025`, sin conectarse directamente a la red perimetral.

### Consideraciones de aislamiento y límites

Mailpit quedó conectado simultáneamente a `encit_control_edge` y `ojs_internal`, por lo que es un servicio con dos interfaces de red y constituye un punto de enlace entre ambas redes. La opción `Internal=true` restringe la conectividad externa directa de los contenedores conectados a `ojs_internal`, pero no convierte a Mailpit en un filtro de tráfico entre redes.

No se inició ni recreó ningún servicio OJS o MariaDB. No se creó ni ejecutó Compose, no se probó todavía una sesión SMTP desde un contenedor OJS y no se habilitaron worker/scheduler. PROD no fue modificado.

- [x] Inspeccionar las redes Docker y la conectividad inicial de Mailpit.
- [x] Crear `ojs_internal` como red bridge interna.
- [x] Conectar Mailpit a `ojs_internal` conservando `encit_control_edge`.
- [x] Verificar ambas conexiones, alias DNS y estado del contenedor.
- [x] Validar resolución DNS y conexión TCP/SMTP desde la imagen OJS mediante un contenedor efímero.
- [ ] Validar Compose y obtener autorización independiente antes de iniciar servicios.


## 30. Validación DNS y SMTP desde la imagen OJS (30-nov-2026)

Con la red `ojs_internal` creada y Mailpit conectado a ella, se ejecutó una prueba desde un contenedor efímero basado en la imagen OJS local. La prueba no requirió iniciar los servicios persistentes de la aplicación.

### Resultados

- La precondición confirmó `ojs_internal` con `Internal=true`.
- La resolución DNS del nombre `mailpit` fue correcta y devolvió `172.22.0.2`, dirección de Mailpit en `ojs_internal`.
- La conexión TCP al puerto SMTP `1025` se estableció correctamente.
- Mailpit respondió con el saludo SMTP `220`.
- El comando `EHLO` fue aceptado y recibió la respuesta `250`.

**Resultado:** resolución DNS, conectividad TCP y diálogo SMTP inicial desde la imagen OJS validados. Esto acredita la comunicación con Mailpit en el entorno de prueba; no equivale a validar el envío de un mensaje completo desde OJS ni la entrega/visualización de correo en una sesión de usuario.

### Estado operativo y límites

La consulta de contenedores OJS persistentes reportó únicamente los encabezados `NAMES` y `STATUS`, sin filas. Por tanto, no había contenedores OJS persistentes en ejecución en esa consulta. La prueba de conectividad se realizó con un contenedor efímero y no dejó servicios OJS/MariaDB persistentes iniciados.

No se ejecutó Compose para levantar el stack, no se habilitaron worker/scheduler, no se modificó el proxy y no se realizaron cambios en PROD. La validación está limitada a DNS, TCP y el diálogo SMTP `EHLO`; quedan pendientes la validación estática final de Compose y la autorización independiente para iniciar servicios.

- [x] Confirmar `ojs_internal` con `Internal=true`.
- [x] Validar resolución DNS de `mailpit` desde la imagen OJS.
- [x] Validar conexión TCP al puerto SMTP y saludo `220`.
- [x] Validar aceptación de `EHLO` con respuesta `250`.
- [x] Confirmar que la prueba no dejó contenedores OJS persistentes en ejecución.
- [ ] Validar Compose y obtener autorización independiente antes de iniciar servicios.


## 31. Preflight estático de Compose TEST: incompatibilidades de entorno y red (30-nov-2026)

Se completó una inspección de sólo lectura del host `pruebas` y una revisión del manifiesto y los ejemplos versionados en la rama `docs/storage-xitle-hostnames` del PR #1. No se ejecutó `docker compose config`, no se creó ni inició ningún servicio y no se modificó PROD.

### Estado local confirmado en TEST

La inspección reportada por el administrador confirmó:

- `deploy/testing/.env`: existe, propietario `root:root`, modo `0600`; se enumeraron sus nombres de variables sin mostrar valores.
- Variables declaradas: `IMAGE`, `MARIADB_DATABASE`, `MARIADB_PASSWORD`, `MARIADB_ROOT_PASSWORD`, `MARIADB_USER`, `OJS_CONFIG_DIR`, `OJS_FILES_DIR`, `OJS_PUBLIC_DIR`, `OJS_SANDBOX`, `PUBLIC_BASE_URL`, `SMTP_HOST`, `SMTP_PASSWORD`, `SMTP_PORT`, `SMTP_USER`.
- Directorios persistentes: `mariadb` con UID/GID `999:999`, modo `0750`; `config`, `files`, `public` y `cache` con UID/GID `33:33`, modo `0750`.
- `config/config.inc.php`: UID/GID `33:33`, modo `0640`, tamaño 21,564 bytes.
- Redes existentes: `ojs_internal` (bridge, `Internal=true`) y `encit_control_edge` (bridge, `Internal=false`).
- Imágenes locales: `encit/revista:ojs-3.5.0-6-test`, ID `sha256:fc6c786114056dc70319c2a04f4a26389ab80f9b85613cbba1074b6a792146c5`; MariaDB 11.8.9, ID `sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`.
- No hay contenedores cuyo nombre coincida con `revista-test`.
- El checkout local Gitea sigue en `feature/ojs-3.5-dockerfile`, con `deploy/` sin seguimiento (`?? deploy/`).

### Incompatibilidades encontradas en los archivos versionados del PR

Se inspeccionaron `repos/revista/deploy/testing/docker-compose.yml`, `repos/revista/deploy/testing/.env.example` y `repos/revista/scripts/generate-config.sh` en la rama del PR. El Compose presenta estas discrepancias respecto del entorno TEST ya preparado:

1. **Variables sin correspondencia:** el Compose requiere `REGISTRY` e `IMAGE_TAG` para formar la imagen `${REGISTRY}/encit/ojs:${IMAGE_TAG}`, pero el `.env` real inspeccionado declara `IMAGE` y no declara aquellas dos variables. La imagen local validada se llama `encit/revista:ojs-3.5.0-6-test`, no `git.infra.encit.unam.mx/encit/ojs:...`.
2. **Rutas de persistencia ausentes:** el Compose referencia `MARIADB_DATA_DIR` y `OJS_CACHE_DIR`; ninguna aparece entre las variables declaradas en el `.env` real. Las carpetas existen en el host, pero el Compose no puede inferir sus rutas a partir de `MARIADB_DATA_DIR` y `OJS_CACHE_DIR` si no se definen.
3. **Red interna no reutilizada explícitamente:** el Compose declara `ojs_internal` como una red bridge administrada por el proyecto, sin `external: true` ni nombre explícito. El host ya tiene una red independiente llamada `ojs_internal` a la que está conectado Mailpit. Con el nombre de proyecto `encit-revista-test`, Compose puede crear una red propia con nombre prefijado, en lugar de reutilizar la red existente; los servicios OJS no compartirían entonces la red donde resuelve `mailpit`.
4. **Generador versionado desfasado:** el archivo `repos/revista/scripts/generate-config.sh` consultado en el PR usa `REGISTRY`/`IMAGE_TAG`, obtiene la configuración mediante `source` del entorno, espera `OJS_APP_KEY` y configura `installed=On`. El flujo local que se ejecutó y validó en TEST utiliza `IMAGE`, genera secretos sin mostrarlos y dejó `installed=Off`. Son implementaciones distintas; el archivo versionado no representa el generador que produjo la configuración persistente actualmente validada.

El `.env.example` versionado también incluye `OJS_SANDBOX=On` y un marcador de imagen OJS 3.5.0-5, mientras que el entorno persistente validado utiliza `OJS_SANDBOX=Off` y la imagen local OJS 3.5.0-6. El ejemplo no debe copiarse ni utilizarse como entorno operativo sin reconciliarlo.

### Resultado y acciones requeridas

**Resultado: preflight estático bloqueado por incompatibilidad entre Compose, ejemplo de entorno, generador versionado y configuración real de TEST.** No se debe ejecutar `docker compose config` con estos archivos ni intentar iniciar servicios hasta reconciliar las variables, la referencia de imagen, las rutas persistentes y el nombre/reutilización de la red.

Antes de una futura validación estática deben actualizarse coordinadamente los manifiestos y el generador versionados, preservando los secretos fuera de Git, y comprobarse que Compose apunta a la red `ojs_internal` ya existente y a la imagen OJS realmente validada. Los cambios del repositorio Gitea deben realizarse en su rama de aplicación mediante el flujo autorizado; esta revisión no los modifica.

- [x] Confirmar variables presentes en el `.env` real sin revelar valores.
- [x] Confirmar permisos, propietarios y existencia de persistencia y configuración OJS.
- [x] Confirmar redes e imágenes locales disponibles.
- [x] Confirmar ausencia de contenedores OJS/MariaDB persistentes.
- [x] Contrastar Compose TEST, `.env.example` y generador versionados con el estado real.
- [ ] Reconciliar y versionar Compose, ejemplo de entorno y generador.
- [ ] Repetir validación estática de Compose sin exponer secretos.
- [ ] Obtener autorización independiente antes de iniciar MariaDB u OJS.

## 32. Intento de preparación de Compose TEST detenido en precondiciones (30-nov-2026)

Se intentó preparar un manifiesto Compose exclusivo para TEST en el checkout local Gitea `encit/revista`, rama `feature/ojs-3.5-dockerfile`, HEAD `c8ffebca36e8f62315630a8014d3ecf4e6f033bea`. El bloque de preparación terminó inmediatamente después de imprimir el encabezado `========== PRECONDICIONES ==========` y devolvió el control al prompt del usuario `administrador@pruebas`. No se obtuvo un mensaje de error que identifique cuál comprobación produjo la salida; por tanto, la causa exacta permanece sin determinar.

### Estado posterior comprobado

Una inspección posterior de sólo lectura confirmó:

- El checkout permaneció en `feature/ojs-3.5-dockerfile`, con el mismo HEAD `c8ffebc` y sin cambios rastreados; `deploy/` continuó sin seguimiento.
- `deploy/testing/compose.yaml` no existe.
- Las variables `MARIADB_DATA_DIR` y `OJS_CACHE_DIR` no se añadieron ni al `.env` privado ni a `.env.example`.
- El archivo privado `deploy/testing/.env` conservó propietario `root:root`, modo `0600` y tamaño 535 bytes. Sus valores no se mostraron ni se incorporaron a Git.
- Los cinco directorios persistentes TEST (`mariadb`, `config`, `files`, `public` y `cache`) existen.
- Las redes Docker `ojs_internal` y `encit_control_edge` existen.
- Las imágenes locales OJS `encit/revista:ojs-3.5.0-6-test` y MariaDB 11.8.9 están disponibles con los IDs previamente registrados.
- Docker Engine y cliente reportaron versión `29.7.2).

### Resultado y límites

**No se creó ni publicó `compose.yaml`, no se modificaron los archivos de entorno y no se ejecutó `docker compose config`.** Tampoco se ejecutaron `pull`, `create`, `up` ni `start`; no se inició ningún contenedor OJS/MariaDB y no se modificó PROD.

La disponibilidad de directorios, redes e imágenes quedó comprobada por separado, pero no permite identificar retrospectivamente cuál precondición del bloque anterior provocó su terminación. El diseño de Compose propuesto (servicios iniciales `db` y `web`, redes externas existentes y configuración OJS montada en sólo lectura) sigue siendo una propuesta, no un artefacto creado ni validado.

- [x] Reinspeccionar rama, HEAD y estado Git después del intento.
- [x] Confirmar que no se creó `compose.yaml` ni se añadieron variables.
- [x] Confirmar que el `.env` privado conserva propietario y modo, sin revelar su contenido.
- [x] Verificar por separado directorios, redes e imágenes locales.
- [ ] Identificar la precondición exacta que detuvo el bloque, con una comprobación aislada.
- [ ] Preparar Compose TEST y sus variables sólo después de resolver la precondición.
- [ ] Ejecutar validación estática de Compose sin mostrar secretos.
- [ ] Obtener autorización independiente antes de iniciar servicios.

## 33. Compose inicial de TEST creado y validado estáticamente (30-nov-2026)

Tras corregir la comprobación de precondiciones para usar el HEAD real del checkout Gitea, se creó el manifiesto local `deploy/testing/compose.yaml` en `encit/revista`, rama `feature/ojs-3.5-dockerfile`, HEAD `c8ffebca36e8f62315630a8014d3ecf4e6f033bea`.

### Diseño aplicado

- Servicios iniciales: `db` (MariaDB 11.8.9 fijada por digest) y `web` (imagen local `encit/revista:ojs-3.5.0-6-test`).
- MariaDB se conecta únicamente a la red externa existente `ojs_internal`.
- OJS web se conecta a `ojs_internal` y a `encit_control_edge`, con alias `revista-test-web` para el proxy de TEST.
- Ambas redes se declaran como externas para reutilizar las redes existentes, sin que Compose intente crear redes con prefijos de proyecto.
- `config.inc.php` se monta en `/var/www/html/config.inc.php` en sólo lectura.
- Los directorios persistentes se montan en las rutas OJS previstas: MariaDB en `/var/lib/mysql`, archivos privados en `/var/ojs-files`, contenido público en `/var/www/html/public` y caché en `/var/www/html/cache`.
- El servicio web espera a que el healthcheck de MariaDB indique estado saludable.

### Validación observada

El usuario ejecutó la creación y validación en el host TEST y reportó:

- `docker compose config` aceptó el manifiesto.
- Se verificó que sólo se declararon los servicios `db` y `web`.
- Se verificaron las redes externas y el aislamiento de MariaDB en la red interna.
- Se verificó el montaje de `config.inc.php` en sólo lectura.
- Se verificó la dependencia del servicio web respecto al estado saludable de MariaDB.
- El archivo resultante es `/srv/encit/apps/revista/dev/deploy/testing/compose.yaml`, propietario `root:root`, modo `0640`, tamaño reportado 1533 bytes.
- El estado Git local continuó mostrando `?? deploy/`; el artefacto sigue sin seguimiento en el checkout Gitea.

### Alcance y pendientes

**Esta validación es estática, no una prueba de ejecución.** No se crearon ni iniciaron contenedores, no se descargaron imágenes y no se modificó producción. El archivo privado `.env` no se mostró ni se añadió a Git. No se añadieron `MARIADB_DATA_DIR` ni `OJS_CACHE_DIR`; el manifiesto usa directamente las rutas TEST ya comprobadas para MariaDB y caché.

Pendiente antes de desplegar TEST:

- Revisar el manifiesto completo y confirmar su correspondencia con la versión actual del Dockerfile y la configuración de OJS.
- Decidir y documentar el procedimiento de inicialización de MariaDB y la política de respaldos.
- Revisar el comportamiento real de permisos y escritura de los montajes al ejecutar los servicios.
- Autorizar expresamente cualquier `pull`, `create`, `up` o inicio de contenedores.
- Incorporar los artefactos al flujo de versionado de Gitea sólo después de revisar los cambios locales y recibir autorización para commit/push.

- [x] Crear `deploy/testing/compose.yaml` en el checkout local.
- [x] Validar estáticamente la definición Compose.
- [x] Confirmar que no se iniciaron contenedores ni se descargaron imágenes.
- [ ] Revisar el contenido íntegro del Compose y su coherencia con OJS 3.5.0-6.
- [ ] Probar TEST con autorización explícita.

## 34. Revisión de coherencia Compose y OJS 3.5.0-6 (30-nov-2026)

Se realizó una revisión estática del manifiesto local `deploy/testing/compose.yaml`, del Dockerfile de la imagen `encit/revista:ojs-3.5.0-6-test`, de los valores no secretos de `config.inc.php`, de la imagen local y de la configuración efectiva de Nginx.

### Resultados confirmados

- La imagen local reportó las extensiones PHP `mbstring`, `xml`, `intl`, `mysqli`, `pdo_mysql`, `gd` y `zip`. Por tanto, la sospecha inicial de ausencia de `mbstring` no se confirmó y no justifica modificar el Dockerfile.
- La configuración OJS y el Compose coinciden en el hostname de base de datos (`db`), nombre de base de datos, usuario y contraseña; la comparación se hizo sin imprimir los valores de credenciales.
- `files_dir=/var/ojs-files` coincide con el volumen privado del servicio web.
- `public_files_dir=public` coincide con el volumen montado en `/var/www/html/public`.
- SMTP está configurado hacia `mailpit:1025`, coherente con el alias previamente comprobado en `ojs_internal`.
- La URL base es `https://xitle.test.encit.unam.mx`; `force_ssl` en la sección de seguridad y `trust_x_forwarded_for` aparecen habilitados.
- La inspección de la imagen reportó usuario por defecto vacío (Apache/PHP conserva su configuración de ejecución), `WorkingDir=/var/www/html`, puerto expuesto 80 y comando `apache2-foreground`. No hay volúmenes declarados en la imagen que entren en conflicto con los montajes Compose.
- El servicio web depende de que MariaDB esté saludable; MariaDB sólo pertenece a `ojs_internal`, mientras que el servicio web se conecta también a `encit_control_edge`.

### Punto pendiente: Nginx / proxy

El diagnóstico automatizado ejecutó `nginx -T`, pero no localizó un bloque que coincidiera con el hostname TEST mediante el patrón usado. Esto **no demuestra que el vhost esté ausente**: se requiere inspeccionar el volcado completo o buscar el hostname, el alias upstream `revista-test-web` y los encabezados `Host`, `X-Forwarded-For`, `X-Forwarded-Proto` en la configuración efectiva. No se da por validado el recorrido proxy → OJS hasta completar esa inspección.

### Alcance y decisión

La revisión confirma la coherencia de las conexiones, rutas, credenciales (por comparación booleana), SMTP y extensiones PHP observadas en la imagen. No es una prueba de arranque ni de funcionamiento de la aplicación. No se modificó el Dockerfile, Compose, `.env` ni la configuración OJS; no se iniciaron servicios OJS/MariaDB ni se modificó producción.

Pendiente antes de autorizar el despliegue de TEST:
- Inspeccionar el vhost efectivo de Nginx y confirmar el upstream `revista-test-web:80` y los encabezados de proxy.
- Validar en ejecución los permisos de escritura de los montajes persistentes.
- Probar inicialización/conexión real de MariaDB y el flujo HTTP de OJS, con autorización expresa.
- Definir el procedimiento de respaldo y recuperación de la base de datos y archivos persistentes.

- [x] Revisar íntegramente el Compose y contrastar rutas y servicios con OJS.
- [x] Comprobar extensiones PHP relevantes en la imagen local.
- [x] Comparar configuración OJS con variables Compose sin mostrar secretos.
- [ ] Confirmar la configuración efectiva del proxy Nginx.
- [ ] Ejecutar pruebas de integración TEST sólo con autorización explícita.


## 35. Inspección del vhost efectivo Nginx TEST: discrepancia de hostname (30-nov-2026)

Se completó la inspección de sólo lectura del volcado efectivo de Nginx dentro del contenedor `encit-control-platform-proxy-1`. La prueba `nginx -t` reportó que la sintaxis es correcta y que la configuración puede cargarse. El volcado `nginx -T` identificó explícitamente el archivo `/etc/nginx/conf.d/revista.test.encit.unam.mx.conf`.

### Configuración observada

- Los bloques HTTP (puerto 80) y HTTPS (puerto 443) declaran `server_name revista.test.encit.unam.mx`.
- El bloque HTTP redirige a HTTPS conservando `$host` y `$request_uri`.
- El bloque HTTPS utiliza `/etc/nginx/certs/wildcard-test.crt` y su clave correspondiente.
- El upstream se define como `http://revista-test-web:80`, coherente con el alias de red configurado para el servicio web OJS.
- Se reenvían los encabezados `Host`, `X-Real-IP`, `X-Forwarded-For` y `X-Forwarded-Proto: https`; también se configuran los encabezados de Upgrade/Connection.
- El resolver configurado es `127.0.0.11`.

### Discrepancia confirmada

La configuración OJS TEST inspeccionada en la sección 34 utiliza `https://xitle.test.encit.unam.mx` como `base_url` y `xitle.test.encit.unam.mx` en `allowed_hosts`. En cambio, el vhost efectivo de Nginx sólo declara `revista.test.encit.unam.mx` en ambos bloques.

**Resultado: el upstream y los encabezados de proxy son coherentes, pero el hostname público no coincide entre OJS y Nginx.** Por ello no se considera validado el recorrido HTTPS hacia OJS para `xitle.test.encit.unam.mx`. Una petición con ese hostname no coincide con el `server_name` de este vhost y puede ser atendida por el servidor virtual por defecto u otro bloque, según la configuración restante.

La salida confirma el nombre del archivo de certificado configurado, pero no muestra su Subject ni SAN; por tanto, no se afirma que el certificado cubra `xitle.test.encit.unam.mx`. Esa cobertura debe comprobarse antes de corregir o habilitar el hostname. Tampoco se realizó una petición HTTP/HTTPS de extremo a extremo.

### Acciones pendientes y límites

- Revisar el certificado `wildcard-test.crt` y confirmar mediante sus SAN que cubre `xitle.test.encit.unam.mx`.
- Acordar el hostname canónico de TEST y alinear el `server_name` de Nginx, DNS/certificado y configuración OJS. No cambiarlo todavía sin revisar el alcance de otros vhosts y nombres heredados.
- Después de cualquier cambio autorizado, validar `nginx -t`, recarga controlada y respuesta HTTPS con el hostname correcto.
- Ejecutar una prueba HTTP de extremo a extremo hacia OJS únicamente cuando los servicios estén autorizados e iniciados.

La inspección reportada no modificó archivos, certificados, DNS ni servicios. No se inició OJS ni MariaDB y no se modificó PROD.

- [x] Confirmar que Nginx carga el archivo de vhost TEST y que `nginx -t` es correcto.
- [x] Confirmar el upstream `revista-test-web:80` y los encabezados de proxy.
- [x] Confirmar la discrepancia entre `revista.test.encit.unam.mx` y `xitle.test.encit.unam.mx`.
- [ ] Verificar los SAN del certificado TLS.
- [ ] Alinear hostname, vhost, certificado y configuración OJS mediante un cambio aprobado.
- [ ] Validar HTTPS y el recorrido proxy → OJS en ejecución con autorización expresa.


## 36. Verificación SAN del certificado TLS de TEST (30-nov-2026)

Se inspeccionó el certificado configurado en el vhost TEST, dentro del contenedor `encit-control-platform-proxy-1`, mediante `openssl x509`. La consulta fue de sólo lectura y reportó:

- Archivo: `/etc/nginx/certs/wildcard-test.crt`.
- Subject: `C=MX, O=UNAM, OU=ENCiT, CN=*.test.encit.unam.mx`.
- Issuer: `ENCiT Internal Root CA`.
- Vigencia: desde el 21-ago-2026 22:30:41 GMT hasta el 23-nov-2028 22:30:41 GMT.
- SAN: `DNS:*.test.encit.unam.mx` y `DNS:test.encit.unam.mx`.

**Resultado:** el SAN comodín `*.test.encit.unam.mx` cubre tanto `xitle.test.encit.unam.mx` como `revista.test.encit.unam.mx`, al ser nombres con un único nivel inmediatamente anterior a `test.encit.unam.mx`. Por tanto, el certificado actual no necesita sustituirse para utilizar el hostname canónico `xitle.test.encit.unam.mx`. La cobertura se determina por SAN; el CN coincide también con el comodín.

### Conclusión consolidada

La discrepancia pendiente identificada en la sección 35 queda acotada al enrutamiento por nombre en Nginx: ambos bloques HTTP/HTTPS todavía declaran `server_name revista.test.encit.unam.mx`, mientras que OJS utiliza `xitle.test.encit.unam.mx`. El upstream `revista-test-web:80` y los encabezados de proxy observados siguen siendo coherentes con Compose. El certificado ya cubre el hostname OJS.

El cambio mínimo propuesto, pendiente de aprobación, es sustituir el `server_name` en ambos bloques por `xitle.test.encit.unam.mx`. El nombre del archivo de configuración y el alias interno `revista-test-web` pueden conservarse; no es necesario cambiar el certificado. Antes de modificar Nginx debe comprobarse la resolución DNS interna del hostname y el alcance de cualquier consumidor del nombre heredado.

No se modificaron Nginx, DNS, certificados, configuración OJS ni servicios. No se realizó handshake TLS ni petición HTTPS de extremo a extremo; tampoco se inició OJS/MariaDB ni se modificó PROD.

- [x] Inspeccionar Subject, Issuer, vigencia y SAN del certificado TLS.
- [x] Confirmar que el SAN cubre `xitle.test.encit.unam.mx`.
- [x] Determinar que no se requiere sustituir el certificado para el hostname canónico.
- [ ] Aprobar y aplicar la alineación de `server_name` en ambos bloques Nginx.
- [ ] Validar DNS interno, `nginx -t`, recarga controlada y HTTPS extremo a extremo con autorización expresa.


## 37. Preflight DNS y referencias del hostname de Revista TEST (30-nov-2026)

Se ejecutó una inspección de sólo lectura desde el contenedor `encit-control-platform-proxy-1`. Se consultó la resolución IPv4 de los dos nombres y se buscaron referencias en `/etc/nginx` y en el volcado efectivo `nginx -T`.

### Resultados observados

- La consulta de `xitle.test.encit.unam.mx` desde el contenedor no obtuvo resolución IPv4.
- La consulta de `revista.test.encit.unam.mx` tampoco obtuvo resolución IPv4.
- En los archivos de `/etc/nginx`, las únicas referencias encontradas a esos hostnames corresponden a las dos directivas `server_name revista.test.encit.unam.mx` del vhost `/etc/nginx/conf.d/revista.test.encit.unam.mx.conf`.
- El alias upstream `revista-test-web` aparece en ese mismo vhost.
- El volcado efectivo `nginx -T` confirma la carga del vhost y no muestra referencias a `xitle.test.encit.unam.mx`.

### Interpretación y límites

El preflight no permite concluir todavía si faltan registros DNS institucionales o si existe un problema en la resolución/reenvío DNS del contenedor Docker. Las consultas se realizaron desde el contenedor proxy, no directamente contra los servidores DNS institucionales. Por tanto, no se considera validada la resolución del hostname canónico ni del nombre heredado.

No se modificaron DNS, Nginx, certificados ni servicios. No se recargó Nginx, no se inició OJS/MariaDB y no se modificó PROD.

- [x] Consultar resolución IPv4 de ambos hostnames desde el contenedor proxy.
- [x] Buscar referencias de ambos hostnames y del alias upstream en `/etc/nginx` y `nginx -T`.
- [ ] Comprobar configuración y resolución DNS desde el host TEST y distinguirla de la resolución dentro de Docker.
- [ ] Confirmar el mecanismo de resolución DNS exclusivamente interno y los registros privados previstos; no solicitar publicación DNS pública.
- [ ] Sólo después de validar DNS, aprobar y aplicar la alineación de `server_name`.


## 38. Comparación de resolución DNS entre host TEST y contenedor proxy (30-nov-2026)

Se comparó la resolución IPv4 desde el host `pruebas` y la configuración DNS del contenedor `encit-control-platform-proxy-1`.

### Resultados observados

- El host TEST tiene configurados como resolvers `132.248.10.2` y `132.248.204.1` en `/etc/resolv.conf`.
- `resolvectl` no está disponible en el host.
- Desde el host, `getent ahostsv4` no obtuvo resolución para `xitle.test.encit.unam.mx` ni para `revista.test.encit.unam.mx`.
- El contenedor proxy utiliza el resolver interno de Docker `127.0.0.11`, que reenvía consultas a los resolvers del host `132.248.10.2` y `132.248.204.1`.

### Interpretación y límites

La falta de resolución se reproduce en el propio host, por lo que no es un problema exclusivo del resolver interno de Docker. Aún no se conoce si los servidores DNS responden con NXDOMAIN, si existe un fallo de consulta/alcance o si los registros no están publicados en esos resolvers. No se deben cambiar los `server_name` ni recargar Nginx hasta determinar el resultado de consultas directas a ambos resolvers y confirmar el mecanismo de resolución privada previsto. Esta validación no implica solicitar ni habilitar registros DNS públicos.

No se modificaron DNS, Nginx, certificados ni servicios. No se inició OJS/MariaDB y no se modificó PROD.

- [x] Comparar resolución desde host y contenedor.
- [ ] Consultar directamente ambos resolvers institucionales y distinguir NXDOMAIN de timeout/error.
- [ ] Confirmar con los responsables del DNS institucional el mecanismo de resolución privada previsto para TEST, sin publicar registros en DNS público.


## 39. Aclaración del alcance de red y DNS de TEST (30-nov-2026)

Se ratifica el diseño de seguridad del entorno: **TEST es exclusivamente interno y no debe ser accesible desde Internet**. El hostname `xitle.test.encit.unam.mx` es un nombre de uso interno; su resolución debe realizarse mediante el mecanismo DNS privado/institucional definido para las redes autorizadas. No se debe solicitar su publicación en DNS público ni crear una exposición externa para resolver la discrepancia detectada.

La falta de resolución observada desde `pruebas` usando los resolvers configurados (`132.248.10.2` y `132.248.204.1`) sólo demuestra que esos resolvers, consultados desde ese host en esa prueba, no proporcionaron una respuesta IPv4 utilizable. No demuestra que el nombre deba publicarse públicamente ni que la política de acceso interno deba cambiarse.

El siguiente diagnóstico debe identificar cuál es el mecanismo interno previsto (por ejemplo, zona privada institucional, DNS interno específico o resolución administrada en la red autorizada) y comprobar la resolución desde un cliente perteneciente a esa red. La publicación pública, el acceso desde Internet y cualquier apertura de firewall quedan fuera del alcance y contradicen el diseño de TEST.

No se modificaron DNS, Nginx, firewall, certificados ni servicios. No se inició OJS/MariaDB y no se modificó PROD.

- [x] Ratificar que TEST debe permanecer interno y no publicarse en DNS público.
- [ ] Identificar el mecanismo DNS privado/institucional y el resolver que debe utilizar la red autorizada.
- [ ] Validar la resolución interna y el acceso restringido antes de modificar el enrutamiento Nginx.


## 40. Corrección del diagnóstico: DNS privado OPNsense para DEV y TEST (30-nov-2026)

Se aclara y corrige la interpretación de las secciones 37–39. **DEV y TEST son entornos internos** y sus nombres deben resolverse mediante el DNS privado de OPNsense previamente configurado y documentado. No se deben publicar sus registros en DNS públicos ni habilitar acceso desde Internet.

### Diseño DNS interno ya establecido

- En la VLAN 50, el resolver DNS de OPNsense es `10.129.100.1`; el servidor `pruebas` utiliza `10.129.100.2`.
- Los Host Overrides internos documentados incluyen `xitle.dev.encit.unam.mx` y `xitle.test.encit.unam.mx`, ambos dirigidos al servidor interno `10.129.100.2`.
- El resolver de Docker `127.0.0.11` no constituye el DNS autoritativo de estos nombres: reenvía las consultas según los DNS configurados para el contenedor/host.
- La resolución de nombres internos debe probarse consultando OPNsense desde las redes autorizadas. Los resolvers institucionales externos `132.248.10.2` y `132.248.204.1` no son la referencia para validar los Host Overrides privados.

### Reinterpretación de la inspección del 30-nov-2026

El host `pruebas` reportó en `/etc/resolv.conf` los resolvers `132.248.10.2` y `132.248.204.1`, y no obtuvo respuesta IPv4 para `xitle.test.encit.unam.mx` ni `revista.test.encit.unam.mx`. El contenedor proxy usa `127.0.0.11` y hereda esos resolvers externos.

Este resultado evidencia una **desalineación de la configuración DNS efectiva del host TEST respecto del diseño interno documentado**. No evidencia una necesidad de publicar registros públicos, ni permite concluir que el Host Override de OPNsense esté ausente. Las consultas anteriores no se dirigieron al resolver privado previsto.

### Decisiones y acciones pendientes

- Mantener DEV y TEST privados, sin publicación DNS pública y sin exposición desde Internet.
- Verificar directamente en OPNsense el estado de los Host Overrides y consultar `xitle.test.encit.unam.mx` y `xitle.dev.encit.unam.mx` contra `10.129.100.1` desde la VLAN 50.
- Corregir de forma controlada la configuración DNS del host TEST y la resolución heredada por Docker para que utilicen el resolver interno previsto; antes, inspeccionar el mecanismo persistente de configuración de red del host y el Compose del proxy. No editar todavía esos archivos ni reiniciar servicios.
- Verificar que los clientes de las redes autorizadas resuelvan los nombres internos y que las redes no autorizadas/Internet no tengan acceso a DEV ni TEST.
- Una vez comprobada la resolución privada, alinear el `server_name` de Nginx con `xitle.test.encit.unam.mx`, conservando el alias interno upstream `revista-test-web`; aplicar el cambio sólo con autorización y validar `nginx -t` y HTTPS desde la red interna.

Esta corrección es documental y de interpretación. No se modificaron OPNsense, DNS, Nginx, firewall, certificados, archivos del host ni servicios. No se inició OJS/MariaDB y no se modificó PROD.


## 41. Validación directa de Host Overrides en DNS privado OPNsense (30-nov-2026)

Desde el host TEST `pruebas` se consultó directamente el resolver OPNsense de la VLAN 50, `10.129.100.1`, mediante consultas DNS tipo A para los hostnames internos de DEV y TEST.

### Resultados observados

Ambas consultas devolvieron `NOERROR`, con las banderas `aa` (respuesta autoritativa) y `rd`:

| Consulta | TTL | Respuesta A |
|---|---:|---|
| `xitle.dev.encit.unam.mx` | 3600 | `10.129.100.2` |
| `xitle.test.encit.unam.mx` | 3600 | `10.129.100.2` |

### Conclusión

**Los Host Overrides de OPNsense funcionan y entregan las direcciones internas previstas para DEV y TEST.** Queda confirmado que OPNsense `10.129.100.1` es el resolver privado que debe utilizar el host TEST y los clientes de la VLAN/red autorizada para resolver estos nombres.

La falta de resolución observada previamente con los resolvers `132.248.10.2` y `132.248.204.1` se explica por la diferencia entre los DNS institucionales configurados actualmente en el host y el DNS privado OPNsense definido en la arquitectura. El contenedor Docker usa `127.0.0.11` y reenvía las consultas a los resolvers configurados para él, por lo que también deberá verificarse su resolución después de corregir el DNS efectivo del host.

### Siguientes acciones

- Inspeccionar el mecanismo persistente que configura DNS en `pruebas` (NetworkManager, systemd-networkd, ifupdown u otro) antes de cambiarlo.
- Alinear el DNS del host TEST con `10.129.100.1` sin sobrescribir de forma improvisada la configuración de red persistente.
- Verificar que el contenedor proxy pueda resolver ambos nombres internos después de la corrección.
- Comprobar desde clientes de las redes autorizadas la resolución interna y mantener bloqueado el acceso desde redes no autorizadas/Internet.
- Una vez resuelto el hostname desde el entorno interno, corregir el `server_name` del vhost TEST para que coincida con `xitle.test.encit.unam.mx`, mediante cambio aprobado y validación posterior.

La consulta DNS fue de sólo lectura. No se modificaron OPNsense, DNS, archivos del host, Docker, Nginx, firewall, certificados ni servicios. No se inició OJS/MariaDB y no se modificó PROD.


## 42. Corrección del DNS del host TEST y del proxy Docker (30-nov-2026)

Se corrigió la resolución DNS privada del host `pruebas` y del contenedor proxy compartido, manteniendo DEV y TEST dentro de la red interna. El cambio se realizó después de confirmar directamente contra OPNsense `10.129.100.1` que los Host Overrides de `xitle.dev.encit.unam.mx` y `xitle.test.encit.unam.mx` responden autoritativamente con `10.129.100.2` (sección 41).

### Diagnóstico confirmado

- La interfaz `eno1` de `pruebas` tiene `10.129.100.2/28` y gateway `10.129.100.1`; la administra `ifupdown` mediante `/etc/network/interfaces`.
- `systemd-networkd` estaba activo, pero mostraba `eno1` como `unmanaged`; no había archivos de configuración de networkd para esa interfaz.
- `resolvconf` y `systemd-resolved` no estaban instalados. Por ello, la directiva `dns-nameservers` de ifupdown no estaba generando el contenido efectivo de `/etc/resolv.conf`.
- El archivo regular `/etc/resolv.conf` contenía los DNS institucionales `132.248.10.2` y `132.248.204.1`, que no resuelven los Host Overrides privados.
- El proxy `encit-control-platform-proxy-1` utilizaba el resolver Docker `127.0.0.11`, pero sus servidores de reenvío heredados eran los dos DNS institucionales. El servicio pertenece al proyecto Compose `encit-control-platform`, definido en `/srv/encit/platform/control/docker-compose.yml`.

### Cambios aplicados en TEST

1. Se respaldó `/etc/resolv.conf` como `/etc/resolv.conf.bak-20261130-173547`.
2. Se sustituyó el contenido efectivo de `/etc/resolv.conf` para declarar únicamente `nameserver 10.129.100.1`.
3. Se actualizó la directiva `dns-nameservers` de `/etc/network/interfaces` para declarar únicamente `10.129.100.1`. No se cambió la dirección IP, la máscara, el gateway ni se reinició la interfaz.
4. Se respaldó el Compose como `/srv/encit/platform/control/docker-compose.yml.bak-20261130-173925`.
5. Se añadió `dns: [10.129.100.1]` al servicio `proxy` del Compose. No se modificó `daemon.json`, que no existe en el host.
6. `docker compose config -q` terminó correctamente.
7. Se recreó exclusivamente el servicio `proxy` con `docker compose up -d --no-deps --force-recreate proxy`. No se recrearon Gitea, Jenkins, Mailpit, sus bases de datos ni Docker Engine.

### Validaciones posteriores

- Desde el host `pruebas`, `getent ahostsv4` resolvió `xitle.dev.encit.unam.mx` y `xitle.test.encit.unam.mx` a `10.129.100.2`.
- El `/etc/resolv.conf` del proxy conserva `nameserver 127.0.0.11`; Docker reporta como único servidor de reenvío `10.129.100.1`.
- Desde el contenedor proxy, `getent ahostsv4` resolvió ambos nombres internos a `10.129.100.2`.
- `nginx -t` dentro del proxy reportó que la sintaxis es correcta y que la prueba de configuración fue exitosa.
- El contenedor proxy quedó en estado `Up` y conserva las publicaciones TCP 80 y 443.

### Alcance, límites y siguientes pasos

La resolución privada desde el host y el proxy queda validada. La recreación del proxy produjo una interrupción breve potencial de los accesos web publicados; el resultado posterior muestra el contenedor activo. No se reinició Docker Engine ni se modificaron los otros servicios del proyecto.

No se modificaron OPNsense, reglas de firewall, certificados, configuración OJS ni producción. No se inició OJS/MariaDB. La corrección del DNS no cambia la política de aislamiento: DEV y TEST continúan destinados exclusivamente a las redes internas autorizadas, sin publicación DNS pública ni exposición desde Internet.

Queda pendiente, con la autorización operativa correspondiente, alinear ambos bloques `server_name` del vhost TEST con `xitle.test.encit.unam.mx`, conservando el alias upstream `revista-test-web`; después validar `nginx -t`, recarga controlada y HTTPS interno. La resolución DNS correcta por sí sola no valida todavía el recorrido HTTPS extremo a extremo.

- [x] Identificar ifupdown como gestor efectivo de `eno1` y diagnosticar la ausencia de integración resolvconf.
- [x] Configurar el DNS privado OPNsense como DNS efectivo y persistente declarado para el host TEST.
- [x] Declarar el DNS privado explícitamente en el servicio proxy del Compose.
- [x] Validar la sintaxis del Compose, la resolución desde host y proxy, y `nginx -t`.
- [x] Recrear únicamente el proxy y comprobar su estado posterior.
- [ ] Alinear el hostname del vhost TEST y validar HTTPS interno extremo a extremo.


## 43. Alineación del vhost Nginx con el hostname canónico TEST (30-nov-2026)

Con la resolución DNS privada ya corregida y validada desde el host TEST y el proxy (sección 42), se alineó el vhost Nginx con el hostname canónico interno `xitle.test.encit.unam.mx`.

### Cambio aplicado

- Archivo fuente en el host: `/srv/encit/platform/control/proxy/conf.d/revista.test.encit.unam.mx.conf`.
- Respaldo creado antes de editar: `/srv/encit/platform/control/proxy/conf.d/revista.test.encit.unam.mx.conf.bak-20261130-174149`.
- Se sustituyeron únicamente las dos directivas `server_name revista.test.encit.unam.mx;` (bloques HTTP/80 y HTTPS/443) por `server_name xitle.test.encit.unam.mx;`.
- Se conservaron el nombre del archivo, el certificado `wildcard-test.crt`, su clave, el resolver Docker y el upstream `http://revista-test-web:80`. No se modificaron alias Docker ni la configuración OJS.
- `nginx -t` terminó correctamente y se ejecutó una recarga graciosa de Nginx. El volcado efectivo `nginx -T` confirmó el hostname nuevo en ambos bloques.

### Validaciones HTTP/HTTPS

- Una petición HTTP con resolución forzada local al puerto 80 devolvió `301 Moved Permanently` y `Location: https://xitle.test.encit.unam.mx/`.
- Una petición HTTPS con resolución forzada local al puerto 443 completó la negociación TLS y recibió `HTTP/2 502` desde Nginx. La prueba utilizó `curl -k`, por lo que **no valida la cadena de confianza ni la verificación del nombre del certificado**.
- El `502 Bad Gateway` es compatible con el estado previsto: el upstream OJS `revista-test-web:80` todavía no está activo. No demuestra un fallo de TLS ni acredita que OJS funcione.
- El contenedor `encit-control-platform-proxy-1` permaneció en estado `Up`.

### Alcance y pendientes

El vhost ya reconoce el hostname canónico y HTTP redirige a HTTPS. La cobertura SAN del certificado wildcard fue comprobada previamente en la sección 36, pero queda pendiente validar la cadena de confianza y el nombre durante un handshake sin omitir la verificación. También queda pendiente probar el recorrido HTTPS hacia OJS cuando su inicio sea autorizado.

No se inició OJS ni MariaDB. No se modificaron DNS, firewall, certificados, redes Docker, producción ni los demás servicios del proxy.

- [x] Respaldar el vhost antes del cambio.
- [x] Alinear ambos bloques `server_name` con `xitle.test.encit.unam.mx`.
- [x] Validar `nginx -t`, recargar Nginx y comprobar la configuración efectiva.
- [x] Confirmar la redirección HTTP a HTTPS con el hostname canónico.
- [x] Confirmar que el vhost HTTPS responde y que el proxy permanece activo.
- [ ] Validar cadena de confianza y hostname del certificado sin desactivar la verificación TLS.
- [ ] Validar proxy → OJS con OJS/MariaDB iniciados mediante autorización expresa.


## 44. Verificación de confianza TLS para el hostname canónico TEST (30-nov-2026)

Después de alinear el vhost Nginx con `xitle.test.encit.unam.mx` (sección 43), se verificó el certificado presentado por el proxy desde el propio host TEST, usando la CA raíz interna ENCiT y sin desactivar la verificación TLS.

### Pruebas realizadas

- Almacén CA utilizado: `/usr/local/share/ca-certificates/encit-internal-root-ca.crt`.
- `openssl s_client` se conectó a `127.0.0.1:443`, envió SNI `xitle.test.encit.unam.mx`, verificó la cadena con `-CAfile`, comprobó el nombre con `-verify_hostname` y exigió el resultado mediante `-verify_return_error`.
- Resultado: `Verification: OK` y `Verify return code: 0 (ok)`.
- `curl` realizó una petición HTTPS con `--cacert` y resolución forzada del hostname a `127.0.0.1`, sin usar `-k`.
- Resultado: `HTTP=502 TLS_VERIFY=0`.

### Interpretación y alcance

La verificación criptográfica de la cadena de confianza y la correspondencia del hostname fueron satisfactorias. El código HTTP 502 indica que Nginx no pudo obtener respuesta del upstream OJS, que permanece intencionalmente sin iniciar; no invalida la negociación TLS.

Con las secciones 42–44 quedan comprobados el DNS privado desde host y proxy, la selección del vhost, la redirección HTTP a HTTPS y la confianza TLS para el hostname canónico. Sigue pendiente la prueba funcional de proxy hacia OJS cuando se autorice iniciar OJS y MariaDB.

No se inició ningún contenedor OJS/MariaDB ni se modificaron certificados, CA, firewall, DNS, producción o los demás servicios.

- [x] Validar cadena de confianza con la CA raíz interna ENCiT.
- [x] Validar hostname `xitle.test.encit.unam.mx` durante el handshake TLS.
- [x] Confirmar HTTPS con `curl` y verificación TLS activa (`TLS_VERIFY=0`).
- [ ] Validar respuesta funcional de OJS a través del proxy, tras autorización expresa para iniciar los servicios.


## 45. Inicio de MariaDB y OJS y validación funcional del proxy TEST (30-nov-2026)

Con autorización expresa se inició el stack OJS TEST desde `/srv/encit/apps/revista/dev/deploy/testing/compose.yaml` en el host `pruebas`. Antes del arranque se verificaron la identidad del host, los archivos requeridos, sus permisos, las redes Docker y el estado del proxy compartido. La validación `docker compose config -q` terminó correctamente.

### Archivos y permisos observados

| Archivo | Propietario:grupo | Modo |
|---|---|---:|
| `deploy/testing/compose.yaml` | `root:root` | `0640` |
| `deploy/testing/.env` | `root:root` | `0600` |
| Persistencia `config/config.inc.php` | `www-data:www-data` | `0640` |

No se mostraron ni incorporaron valores del archivo `.env` o de `config.inc.php` a la documentación.

### Inicio y estado de los servicios

Se ejecutó `docker compose up -d db web`. Ambos servicios iniciaron correctamente:

- `encit-revista-test-db-1`: MariaDB `11.8.9`, imagen fijada por digest `sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`; estado `Up (healthy)`.
- `encit-revista-test-web-1`: imagen local `encit/revista:ojs-3.5.0-6-test`; estado `Up`.
- El proxy compartido `encit-control-platform-proxy-1` permaneció `Up`.
- La red `ojs_internal` conserva `Internal=true`; `encit_control_edge` utiliza el driver `bridge`.

Apache reportó `resuming normal operations`. MariaDB reportó `ready for connections`. Durante el inicio, el intento de usar `io_uring` devolvió `EPERM`; MariaDB continuó mediante `libaio` y alcanzó el estado saludable. La advertencia no impidió el arranque.

### Validación de conexión y recorrido HTTP/HTTPS

Desde el contenedor web se ejecutó una conexión PHP mysqli usando los parámetros de configuración existentes, sin imprimir credenciales. La consulta de versión y base de datos devolvió:

- Conexión: correcta.
- Servidor: `11.8.9-MariaDB-ubu2404`.
- Base de datos: `ojs`.

A través del proxy y con la CA raíz interna ENCiT configurada explícitamente en `curl --cacert`, se obtuvieron estos resultados:

| Prueba | Resultado |
|---|---|
| HTTPS `https://xitle.test.encit.unam.mx/` | `HTTP=302` |
| Verificación TLS de curl | `TLS_VERIFY=0` |
| Destino del 302 | `http://xitle.test.encit.unam.mx/index.php/index/en/install` |
| HTTP en puerto 80 | `HTTP=301` hacia `https://xitle.test.encit.unam.mx/` |

El 302 demuestra que el proxy alcanza OJS y que la aplicación presenta su ruta de instalación. El resultado `TLS_VERIFY=0`, junto con la validación de CA y hostname documentada en la sección 44, confirma que la petición HTTPS no omitió la verificación del certificado.

### Estado, alcance y siguientes pasos

**Resultado:** MariaDB y OJS están iniciados en TEST; la conexión PHP–MariaDB y el recorrido proxy–OJS están comprobados. El instalador de OJS es accesible en el hostname interno canónico `xitle.test.encit.unam.mx`.

Esto no significa que OJS esté instalado. La configuración conserva `installed=Off`; no se completó el asistente, no se creó una cuenta administradora, no se ejecutaron migraciones ni se habilitaron tareas programadas. DEV/TEST siguen siendo entornos internos, sin publicación DNS pública ni exposición deliberada desde Internet. No se inició ni modificó ningún servicio de PROD.

- [x] Validar identidad del host, archivos, permisos, redes y proxy antes del inicio.
- [x] Validar estáticamente el manifiesto Compose TEST.
- [x] Iniciar MariaDB y OJS con autorización expresa.
- [x] Confirmar MariaDB saludable y Apache activo.
- [x] Confirmar conexión PHP mysqli a la base `ojs`.
- [x] Confirmar redirección HTTP a HTTPS.
- [x] Confirmar HTTPS con verificación de CA/hostname activa y respuesta 302 hacia el instalador.
- [ ] Completar el asistente de instalación OJS en TEST cuando se autorice.
- [ ] Validar persistencia de datos y archivos tras reinicio controlado de los servicios.
- [ ] Mantener PROD sin cambios hasta contar con autorización y un plan de despliegue independiente.


### 45.1. Corrección de detección HTTPS detrás del proxy (30-nov-2026)

Después de iniciar OJS se observó que la respuesta HTTPS inicial devolvía un `Location: http://xitle.test.encit.unam.mx/index.php/index/en/install`. La conexión TLS terminaba correctamente en Nginx, que ya enviaba `X-Forwarded-Proto: https` al upstream, pero OJS generaba una URL HTTP.

La inspección del código de OJS 3.5.0.6 en `lib/pkp/classes/core/PKPRequest.php` confirmó que `PKPRequest::getProtocol()` determina el protocolo a partir de `$_SERVER['HTTPS']` y considera HTTPS sólo cuando su valor es `on`. La opción `trust_x_forwarded_for=On` permite confiar en la dirección de cliente reenviada, pero no configura por sí misma la variable `HTTPS` que usa ese método.

#### Cambio aplicado en la imagen TEST

Se modificó el Dockerfile local del repositorio de aplicación OJS, rama `feature/ojs-3.5-dockerfile`, añadiendo una configuración Apache persistente en la etapa runtime:

```apache
SetEnvIfNoCase X-Forwarded-Proto "^https$" HTTPS=on
```

La imagen ya habilitaba `setenvif_module`; no fue necesario instalar paquetes ni activar módulos adicionales. Nginx sobrescribe `X-Forwarded-Proto` con `https` en el vhost TLS de TEST, por lo que Apache establece `HTTPS=on` para esas peticiones.

- Se reconstruyó `encit/revista:ojs-3.5.0-6-test`.
- ID de imagen resultante: `sha256:06caf89717dc92dd7d2e0e5543fd19ab7cc260d76acbc5f19ce4a06c5d778824`.
- `docker compose config -q` terminó correctamente.
- Se recreó únicamente el servicio web con `up -d --no-deps --force-recreate web`; MariaDB no se recreó y permaneció `healthy`.
- `apache2ctl -t` devolvió `Syntax OK` y la configuración quedó habilitada en `/etc/apache2/conf-enabled/ojs-proxy-https.conf`.

#### Validación posterior

Una petición HTTPS a `https://xitle.test.encit.unam.mx/`, usando `curl --cacert` con la CA interna y resolución local forzada, devolvió:

- Estado: `HTTP/2 302`.
- `TLS_VERIFY=0` (verificación TLS satisfactoria).
- `Location: https://xitle.test.encit.unam.mx/index.php/index/en/install`.

La URL de redirección ahora conserva HTTPS, corrigiendo el comportamiento anterior. El instalador continúa pendiente: `installed=Off`; no se completó el asistente ni se creó una cuenta administradora. El cambio se aplicó y probó en TEST. No se modificó PROD.

**Estado del código de aplicación:** el cambio se reportó en el Dockerfile del checkout local de Gitea `encit/revista`; no se ha informado un commit ni push de ese cambio al repositorio de aplicación. La documentación de este resultado sí se registra en la rama del PR de GitHub.

- [x] Identificar que PKP deriva el protocolo de `$_SERVER['HTTPS']`.
- [x] Añadir la traducción controlada de `X-Forwarded-Proto: https` a `HTTPS=on` en Apache.
- [x] Reconstruir la imagen OJS TEST y recrear sólo el servicio web.
- [x] Validar sintaxis Apache y la redirección HTTPS sin desactivar la verificación TLS.
- [ ] Completar el asistente de instalación OJS en TEST con autorización y datos institucionales aprobados.


### 45.2. Habilitación temporal de escritura de config.inc.php para el instalador (30-nov-2026)

La inspección del código del instalador PKP confirmó que la instalación necesita persistir cambios en `config.inc.php`: `lib/pkp/classes/install/Installer.php` invoca `ConfigParser::writeConfig()` y `lib/pkp/classes/install/PKPInstall.php` establece `installed=On`. El archivo estaba montado en el contenedor web como sólo lectura (`RW=false`), por lo que el asistente no podría guardar la configuración final.

#### Cambio temporal aplicado en TEST

Se modificó exclusivamente la opción del bind mount de `/var/www/html/config.inc.php` en `deploy/testing/compose.yaml`, de `read_only: true` a `read_only: false`. Los demás volúmenes no se modificaron.

- Respaldo del Compose previo: `/srv/encit/apps/revista/dev/deploy/testing/compose.yaml.bak-preinstall-20261130-180357`.
- `docker compose --env-file .env -f compose.yaml config -q`: correcto.
- Se recreó únicamente el servicio `web` mediante `up -d --no-deps --force-recreate web`.
- Docker Inspect confirmó que el montaje de configuración quedó con `RW=true`.
- La prueba de escritura como usuario `www-data` sobre `/var/www/html/config.inc.php` terminó correctamente.
- MariaDB no se recreó y permaneció `Up (healthy)`.
- Al finalizar la consulta, el contenedor web aparecía `Up`; la salida se obtuvo inmediatamente después de iniciarlo.

#### Estado y controles pendientes

La escritura se habilitó para permitir que el instalador guarde la configuración y cambie `installed` a `On`. **Esto no significa que OJS esté instalado**: no se ha ejecutado ni completado el asistente y no se ha creado una cuenta administradora.

Antes de abrir y completar el instalador se debe mantener el acceso administrativo restringido y no compartir contraseñas ni secretos. Tras finalizar la instalación se debe volver a montar `config.inc.php` con `read_only: true`, recrear únicamente el servicio web y comprobar `RW=false`, los permisos del archivo, `installed=On`, la conexión a MariaDB y la respuesta HTTPS a través del proxy.

El cambio es temporal y sólo corresponde a TEST. No se modificó PROD. No se documentan valores de `.env` ni contenido sensible de `config.inc.php`.

- [x] Inspeccionar el código PKP y confirmar que el instalador escribe `config.inc.php`.
- [x] Confirmar que el montaje original impedía la escritura (`RW=false`).
- [x] Respaldar el Compose antes de cambiar el montaje.
- [x] Habilitar temporalmente escritura sólo en el bind mount de configuración.
- [x] Validar Compose, recrear únicamente `web` y comprobar escritura como `www-data`.
- [x] Confirmar que MariaDB permaneció `healthy`.
- [ ] Completar el asistente OJS TEST.
- [ ] Restaurar `read_only: true` y validar el montaje de sólo lectura.
- [ ] Validar instalación, persistencia y HTTPS después de completar el asistente.


### 45.3. Instalación completada y cierre del montaje de configuración en TEST (30-nov-2026)

Se completó el asistente web de instalación de OJS 3.5.0-6 en TEST. La comprobación posterior del archivo persistente confirmó `installed = On` en `/srv/encit/data/revista/test/config/config.inc.php`. No se registraron credenciales de administrador ni valores secretos de la configuración.

#### Restauración de sólo lectura

Después de confirmar que la instalación quedó registrada, se respaldó el manifiesto Compose:

- Respaldo: `/srv/encit/apps/revista/dev/deploy/testing/compose.yaml.bak-postinstall-20261130-182409`.
- Se restauró exclusivamente `read_only: true` en el bind mount de `config.inc.php`.
- `docker compose --env-file .env -f compose.yaml config -q`: correcto.
- Se recreó únicamente el servicio `web` mediante `up -d --no-deps --force-recreate web`.
- Docker Inspect confirmó el origen persistente `/srv/encit/data/revista/test/config/config.inc.php` y `RW=false`.
- La consulta posterior confirmó `installed = On`.
- MariaDB no se recreó; permaneció `Up (healthy)`. El contenedor web quedó `Up`.

#### Validación funcional posterior

Tras esperar a que el contenedor web estabilizara, se obtuvieron estos resultados:

| Prueba | Resultado |
|---|---|
| MariaDB | `Up (healthy)` |
| OJS web | `Up` |
| HTTPS a `https://xitle.test.encit.unam.mx/` | `HTTP=200` |
| Verificación TLS de curl con CA interna | `TLS_VERIFY=0` (correcta) |
| HTTP en puerto 80 | `HTTP=301` hacia HTTPS |

Los logs muestran solicitudes correctas del panel administrativo y de recursos estáticos, con respuestas HTTP 200. Esto confirma que OJS continúa atendiendo solicitudes detrás del proxy después de restaurar el montaje de sólo lectura.

#### Observaciones pendientes

En los logs Apache/PHP aparecieron avisos repetidos:

`InvalidArgumentException: Invalid/unsupported locale "en", default locale restored`

Se observaron durante la carga del tema predeterminado y del plugin DataCite. Las solicitudes correspondientes terminaron con HTTP 200; por tanto, el aviso no impidió la respuesta observada, pero queda pendiente investigar por qué OJS intenta resolver la locale `en` cuando el instalador mostraba Spanish (Mexico) (`es_MX`) como idioma principal. No se modificaron las locales ni se deshabilitaron plugins durante esta validación.

Durante el asistente también se reportó un límite máximo de carga de archivos de 2 MB. Queda pendiente revisar y ajustar, mediante un cambio controlado de la configuración PHP de la imagen, `upload_max_filesize` y `post_max_size` antes de validar la carga de documentos. No se aplicó ese ajuste en esta fase.

#### Alcance y estado

La instalación de OJS TEST quedó completada y el archivo de configuración está montado en sólo lectura. Se validaron la persistencia del indicador `installed`, la salud de MariaDB, la disponibilidad del contenedor web y el recorrido HTTP/HTTPS por el proxy con verificación TLS activa. No se inició ni modificó PROD. No se modificó ni publicó código en el repositorio de aplicación Gitea `encit/revista`.

- [x] Completar el asistente web OJS TEST.
- [x] Confirmar `installed = On` en la configuración persistente.
- [x] Restaurar `read_only: true` en el bind mount de configuración.
- [x] Recrear únicamente el servicio web y confirmar `RW=false`.
- [x] Confirmar que MariaDB permanece `healthy`.
- [x] Validar HTTPS HTTP 200 con verificación TLS y HTTP 301 hacia HTTPS.
- [ ] Investigar los avisos de locale `en` y verificar la configuración efectiva de idiomas.
- [ ] Ajustar los límites PHP de carga (2 MB observados) y validar cargas de documentos.
- [ ] Validar persistencia funcional de datos y archivos tras un reinicio controlado.


### 45.4. Diagnóstico de idiomas y preparación de límites PHP (30-nov-2026)

Después de completar la instalación de OJS TEST y restaurar el montaje de configuración en sólo lectura (sección 45.3), se revisaron los avisos PHP de locale y los límites de carga.

#### Diagnóstico de locale

La configuración persistente de OJS indica:

- config.inc.php: locale = es_MX y connection_charset = utf8.
- La tabla site reporta primary_locale = es_MX, installed_locales = ["es_MX"] y supported_locales = ["es_MX"].
- No se encontraron registros de preferencias locale o preferredLocale en user_settings.
- Las búsquedas de ajustes de idioma en site_settings y journal_settings no devolvieron filas.
- El directorio de traducción locale/en existe en el código de OJS.

La inspección de lib/pkp/classes/i18n/Locale.php confirmó que setLocale() valida el locale mediante isLocaleValid() e isSupported(). La lista habilitada se obtiene del contexto o, en su defecto, del sitio (_getSupportedLocales()). En TEST, el sitio sólo tiene habilitado es_MX; por ello en no está soportado por la configuración actual y PKP restaura el idioma principal cuando un componente intenta establecerlo.

Los avisos se observaron durante la inicialización del tema predeterminado y DataCite, pero las solicitudes revisadas respondieron HTTP 200. No se modificaron los idiomas, no se habilitó inglés y no se desactivaron plugins. La inspección no determinó qué componente origina inicialmente la selección de en; queda pendiente si se requiere eliminar esos avisos.

#### Límites PHP observados

La imagen en ejecución no carga un php.ini principal. PHP analiza únicamente los archivos de extensiones en /usr/local/etc/php/conf.d. Los valores efectivos observados fueron:

| Parámetro | Valor observado |
|---|---:|
| upload_max_filesize | 2M |
| post_max_size | 8M |
| memory_limit | 128M |
| max_execution_time | 0 |
| max_input_time | -1 |
| max_file_uploads | 20 |

El proxy Nginx tiene client_max_body_size 256m en su configuración global. El vhost xitle.test.encit.unam.mx no define un límite inferior, por lo que hereda el global. El límite del proxy no restringe la propuesta PHP de 80M para post_max_size.

#### Cambio persistente preparado en el repositorio de aplicación

En el checkout local Gitea encit/revista, rama feature/ojs-3.5-dockerfile, HEAD c8ffebc, se preparó lo siguiente:

- Nuevo archivo docker/php/encit-ojs.ini.
- El Dockerfile copia el archivo a /usr/local/etc/php/conf.d/zz-encit-ojs.ini después de copiar los archivos conf.d de las extensiones.
- Valores propuestos: upload_max_filesize=64M, post_max_size=80M, memory_limit=256M, max_execution_time=120, max_input_time=120 y max_file_uploads=20.
- Se conservaron en el Dockerfile los cambios previos para interpretar X-Forwarded-Proto: https como HTTPS=on en Apache.
- git diff --check terminó sin errores.

El Dockerfile permanece modificado y docker/php/encit-ojs.ini permanece sin seguimiento en el checkout local. No se creó un commit ni se publicó el cambio en Gitea. La nueva configuración aún no forma parte de la imagen ejecutada: no se reconstruyó la imagen, no se recreó el contenedor web y los límites efectivos continúan siendo los valores observados en la tabla anterior.

#### Alcance y pendientes

No se modificó Nginx, la base de datos, la configuración de idiomas ni PROD. No se reconstruyó ni desplegó la imagen.

- [x] Confirmar los idiomas instalados y habilitados en el sitio OJS TEST.
- [x] Revisar las validaciones de locale en PKP y acotar el motivo del rechazo de en.
- [x] Medir los límites PHP efectivos de la imagen.
- [x] Confirmar que el límite global Nginx permite peticiones de 80M.
- [x] Preparar un archivo PHP persistente y su instrucción COPY en el Dockerfile local.
- [ ] Revisar el diff completo y validar la construcción de la imagen OJS con la configuración PHP nueva.
- [ ] Reconstruir la imagen y comprobar los seis valores efectivos dentro de una instancia de prueba.
- [ ] Recrear únicamente el servicio web TEST, con autorización operativa, y comprobar estabilidad y HTTPS.
- [ ] Probar una carga controlada de documento y verificar su persistencia en /srv/encit/data/revista/test/files.


### 45.5. Reconstrucción y validación de límites PHP en imagen OJS TEST (30-nov-2026)

Se revisaron íntegramente el Dockerfile y `docker/php/encit-ojs.ini` del checkout local del repositorio de aplicación Gitea `encit/revista`, rama `feature/ojs-3.5-dockerfile`, HEAD `c8ffebc`. La revisión confirmó que la instrucción COPY incorpora el INI persistente en `/usr/local/etc/php/conf.d/zz-encit-ojs.ini`, después de copiar la configuración PHP de las extensiones. También se comprobó que se conserva la regla Apache que traduce `X-Forwarded-Proto: https` a `HTTPS=on`.

#### Construcción reproducible con contexto mínimo

La primera ejecución no pudo consultar Docker porque la cuenta `administrador` no pertenecía al grupo `docker`. Se verificó que el daemon estaba activo y que el socket era `root:docker`; se agregó la cuenta al grupo mediante `usermod -aG docker administrador` y, tras abrir una nueva sesión, `docker version` confirmó Docker Engine `29.7.2`.

Para evitar incluir archivos de entorno o secretos del checkout en el contexto de construcción, se transmitieron únicamente `Dockerfile` y `docker/php/encit-ojs.ini` mediante un tar a `docker build -`. La construcción terminó correctamente en 71.8 segundos y actualizó la etiqueta local `encit/revista:ojs-3.5.0-6-test`.

- ID de imagen: `sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`.
- Tamaño: 297,989,492 bytes.
- Fecha de creación reportada: `2026-11-30T19:00:43.658074101-06:00`.
- Digest del manifiesto exportado por BuildKit: `sha256:2875532d70b0b8640ed2e4a7e6fdab36bc946d94656cebae903e041bd8f83b28`.
- `apache2ctl -t`: `Syntax OK`.

#### Validación de parámetros PHP en Apache

La primera consulta se realizó con PHP CLI y mostró `max_execution_time=0` y `max_input_time=-1`. Como esos valores no representan necesariamente el SAPI Apache, no se consideraron evidencia suficiente. Se inició un contenedor temporal sin volúmenes ni conexión a redes de aplicación, se consultaron los parámetros por HTTP mediante PHP bajo Apache y se eliminó el contenedor al terminar.

Los seis valores efectivos obtenidos fueron:

| Parámetro | Valor efectivo en Apache |
|---|---:|
| `upload_max_filesize` | `64M` |
| `post_max_size` | `80M` |
| `memory_limit` | `256M` |
| `max_execution_time` | `120` |
| `max_input_time` | `120` |
| `max_file_uploads` | `20` |

La discrepancia inicial queda explicada por la diferencia entre la consulta CLI y la consulta HTTP bajo Apache; la segunda es la validación pertinente para las solicitudes de OJS. El contenedor temporal fue eliminado correctamente.

#### Estado operativo y alcance

La imagen nueva quedó construida y validada a nivel de imagen y de configuración PHP/Apache. **Todavía no se ha recreado el contenedor OJS TEST en ejecución**: el servicio web continúa asociado a la imagen anterior hasta que se autorice la operación. MariaDB no se modificó ni recreó. No se realizó una prueba de carga de documentos, por lo que la aceptación funcional de cargas y su persistencia siguen pendientes.

No se modificó PROD. Tampoco se creó commit ni se publicó el Dockerfile o el INI en Gitea; los cambios del repositorio de aplicación siguen siendo locales según el estado reportado. Esta sección registra la validación en la rama documental del PR de GitHub.

- [x] Revisar el Dockerfile y el INI completos.
- [x] Construir la imagen usando un contexto mínimo que excluye los archivos `.env`.
- [x] Confirmar identidad y tamaño de la nueva imagen.
- [x] Validar sintaxis de Apache.
- [x] Consultar los seis límites PHP mediante HTTP bajo Apache.
- [x] Eliminar el contenedor temporal de validación.
- [ ] Recrear únicamente el servicio web TEST, previa autorización operativa.
- [ ] Confirmar que MariaDB permanece `healthy` y que el montaje de `config.inc.php` continúa en sólo lectura.
- [ ] Validar HTTPS y estabilidad de OJS después de recrear `web`.
- [ ] Realizar una carga controlada y verificar la persistencia del documento.



### 45.6. Inspección de precondiciones para recrear el servicio web TEST (30-nov-2026)

Se repitió la inspección de sólo lectura utilizando `sudo`, porque los archivos de despliegue mantienen permisos restrictivos y no son legibles por la cuenta ordinaria `administrador`.

#### Protección de archivos y validación de Compose

La identidad de la sesión fue UID/GID `1000:1000`, con pertenencia al grupo `docker`. Se confirmaron los permisos:

| Archivo | Propietario | Modo |
|---|---|---:|
| `deploy/testing/.env` | `root:root` | `0600` |
| `deploy/testing/compose.yaml` | `root:root` | `0640` |

La lectura directa de ambos archivos por `administrador` falló con `Permission denied`. No se modificaron propietarios ni permisos. La inspección de configuración se repitió con privilegios y `docker compose --env-file .env -f compose.yaml config -q` terminó con **Compose válido**. No se registró ni compartió el contenido de `.env`.

#### Estado de los servicios antes de la recreación

La salida de Compose y Docker Inspect confirmó:

| Elemento | Resultado observado |
|---|---|
| MariaDB | `running`, `healthy`; imagen fijada `mariadb:11.8.9` por digest |
| Servicio web | `running`; imagen actualmente aplicada `sha256:06caf89717dc92dd7d2e0e5543fd19ab7cc260d76acbc5f19ce4a06c5d778824` |
| Imagen nueva construida | `sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`; aún no aplicada al contenedor |
| Bind mount de configuración | Origen `/srv/encit/data/revista/test/config/config.inc.php`; `RW=false` |
| Archivo persistente | `www-data:www-data`, modo `0640` |

La inspección confirma que la configuración instalada continúa montada en sólo lectura y que MariaDB está saludable. No se leyó ni documentó el contenido sensible de `config.inc.php`.

#### Decisión operativa

Esta consulta fue exclusivamente de lectura. No se ejecutó `docker compose up`, no se recreó ni reinició ningún servicio, no se modificó la base de datos y no se alteró la persistencia. El servicio web permanece asociado a la imagen anterior; la nueva imagen con los límites PHP validados está disponible localmente y lista para una recreación controlada.

La recreación exclusiva de `web` queda pendiente de autorización operativa expresa. Después de autorizarla deberán comprobarse el ID de imagen aplicado, el estado saludable de MariaDB, el montaje `RW=false`, la configuración instalada y la disponibilidad HTTPS. La prueba de carga y persistencia de documentos permanece pendiente. PROD no fue consultado ni modificado.

- [x] Confirmar que `.env` conserva `root:root 0600` y `compose.yaml` conserva `root:root 0640`.
- [x] Validar Compose mediante `sudo` sin relajar permisos.
- [x] Confirmar MariaDB `running (healthy)`.
- [x] Confirmar que web aún usa la imagen anterior y que la nueva imagen está construida.
- [x] Confirmar el origen y modo de sólo lectura del bind mount de configuración.
- [ ] Recrear exclusivamente `web`, previa autorización.
- [ ] Validar imagen aplicada, HTTPS y estabilidad posterior.
- [ ] Probar carga controlada y persistencia de documentos.

### 45.7. Recreación exclusiva de web y validación funcional posterior (30-nov-2026)

Con autorización operativa expresa se recreó exclusivamente el servicio `web` de OJS TEST. Antes de la operación se comprobó que la etiqueta `encit/revista:ojs-3.5.0-6-test` apuntara a la imagen construida y validada en la sección 45.5, y que Compose fuera válido.

#### Imagen aplicada y estado de persistencia

- Imagen aplicada al contenedor `encit-revista-test-web-1`: `sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`; coincide con el ID esperado.
- Contenedor web: `running` después de la recreación.
- Bind mount de `/var/www/html/config.inc.php`: origen persistente `/srv/encit/data/revista/test/config/config.inc.php`, con `RW=false`.
- Configuración OJS persistente: `installed = On`.
- MariaDB: `running`, `healthy`; no se recreó.

#### Validación Apache y recorrido HTTP/HTTPS

Después de la recreación se ejecutaron las comprobaciones siguientes:

| Prueba | Resultado |
|---|---|
| `apache2ctl -t` dentro del contenedor web | `Syntax OK` |
| HTTPS a `https://xitle.test.encit.unam.mx/` | `HTTP=200` |
| Verificación TLS con CA interna | `TLS_VERIFY=0` (correcta) |
| HTTP a `http://xitle.test.encit.unam.mx/` | `HTTP=301` hacia la URL HTTPS |
| Contenedor web | `Up` |
| Contenedor MariaDB | `Up (healthy)` |

La validación se realizó con la CA interna, sin desactivar la verificación TLS. La respuesta HTTP 200 confirma que OJS atiende solicitudes a través del proxy después de aplicar la nueva imagen; la redirección 301 conserva HTTPS.

#### Alcance y pendientes

La recreación se limitó al servicio `web`. No se recreó MariaDB, no se modificaron los volúmenes ni el archivo de configuración y no se alteró PROD. La nueva imagen queda aplicada en TEST y se valida el funcionamiento HTTP/HTTPS, la sintaxis de Apache y la conservación de la configuración instalada en sólo lectura.

Esta validación no incluye una carga documental ni una comprobación de persistencia de archivos subidos. Tampoco acredita que los cambios locales del Dockerfile/INI estén publicados en el repositorio de aplicación Gitea `encit/revista`; no se informó commit ni push de esos cambios.

- [x] Verificar que la etiqueta local corresponde a la imagen validada.
- [x] Validar Compose antes de recrear.
- [x] Recrear exclusivamente el servicio `web`.
- [x] Confirmar el ID de imagen aplicado y el estado `running`.
- [x] Confirmar que `config.inc.php` conserva su origen persistente y `RW=false`.
- [x] Confirmar `installed = On`.
- [x] Confirmar que MariaDB permanece `running (healthy)` sin recrearse.
- [x] Validar sintaxis Apache.
- [x] Validar HTTPS HTTP 200 con verificación TLS correcta y HTTP 301 hacia HTTPS.
- [ ] Realizar una carga controlada de documento y verificar su persistencia en `/srv/encit/data/revista/test/files`.
- [ ] Publicar los cambios de Dockerfile/INI en el repositorio de aplicación Gitea mediante el flujo aprobado.


### 45.8. Publicación de Dockerfile/INI y prueba de carga documental persistente (1-dic-2026)

#### Publicación del repositorio de aplicación Gitea

En el host TEST `pruebas`, checkout `/srv/encit/apps/revista/dev`, se verificaron antes de publicar la rama `feature/ojs-3.5-dockerfile`, HEAD `c8ffebca36e8f62315630a8014d3ec4f6e033bea` y el remoto Gitea `https://git.infra.encit.unam.mx/encit/revista.git`.

Se preparó y revisó el staging, que contenía exclusivamente:
- `Dockerfile`: regla Apache para interpretar `X-Forwarded-Proto: https` como HTTPS y copia del INI PHP a `/usr/local/etc/php/conf.d/zz-encit-ojs.ini`.
- `docker/php/encit-ojs.ini`: límites `upload_max_filesize=64M`, `post_max_size=80M`, `memory_limit=256M`, `max_execution_time=120`, `max_input_time=120` y `max_file_uploads=20`.

`git diff --cached --check` terminó sin errores. Se creó y publicó el commit:
- Rama: `feature/ojs-3.5-dockerfile`.
- Commit: `5ecf8c12f2272ebb632bce9e023fedba99ccc55f`.
- Mensaje: `Add proxy HTTPS and PHP upload limits`.
- Archivos: únicamente `Dockerfile` y `docker/php/encit-ojs.ini`.

El push a Gitea confirmó la creación de la rama remota. Los dos respaldos `Dockerfile.bak-*` y el directorio `deploy/` permanecieron fuera del commit y sin seguimiento; no se publicaron. El estado final reportado mostró únicamente esos elementos sin seguimiento.

#### Creación de revista y carga controlada OJS TEST

Se creó el contexto editorial (revista) desde el panel de administración de OJS TEST y se realizó un envío de prueba desde la interfaz. La inspección de Docker confirmó el bind mount de archivos privados:
- Contenedor: `encit-revista-test-web-1`.
- Destino: `/var/ojs-files`.
- Origen persistente: `/srv/encit/data/revista/test/files`.
- Modo del montaje: lectura/escritura (`RW=true`).

La inspección del almacenamiento se ejecutó con privilegios, porque la cuenta ordinaria no podía recorrer la ruta. Se confirmó:
- Directorio: `/srv/encit/data/revista/test/files`.
- Propietario y grupo: `www-data:www-data`.
- Modo: `0750`.
- Archivo reciente asociado a la estructura de artículos OJS: `journals/1/articles/1/6b0f00833fe4d.pdf`.
- Fecha observada: `2026-12-01 11:14:43` (hora local del host).
- Tamaño: `26969 bytes`.
- Identificación mediante `file`: documento PDF versión 1.4, una página.

El archivo se encuentra bajo el volumen persistente montado en `/var/ojs-files`, dentro de la estructura `journals/1/articles/1`. Esto acredita que un PDF fue escrito en el almacenamiento persistente de TEST durante la prueba. La inspección no abrió ni modificó el contenido del archivo y no prueba persistencia después de reiniciar contenedores; esa prueba queda pendiente y requerirá autorización operativa específica.

#### Alcance

No se modificó PROD. No se reinició ningún servicio ni se eliminó el envío o el documento de prueba. No se registraron credenciales ni secretos.

- [x] Publicar únicamente Dockerfile e INI en la rama de aplicación Gitea.
- [x] Crear el contexto editorial Revista Xitle en OJS TEST.
- [x] Realizar un envío de prueba desde la interfaz.
- [x] Confirmar el montaje persistente `/var/ojs-files` → `/srv/encit/data/revista/test/files`.
- [x] Identificar un PDF reciente en la estructura de archivos de artículos OJS.
- [x] Validar que el documento continúa disponible después de recrear exclusivamente el contenedor web.
- [ ] Evaluar la limpieza del envío y archivo de prueba; no eliminarlos sin autorización.


### 45.9. Validación de persistencia tras recrear exclusivamente web (1-dic-2026)

Con autorización operativa para comprobar la persistencia, se registró primero la identidad del PDF de prueba y el estado de los servicios. El archivo observado antes de la prueba fue:

- Ruta: `/srv/encit/data/revista/test/files/journals/1/articles/1/6b0f00833fe4d.pdf`.
- Tamaño: `26969 bytes`.
- Propietario: `www-data:www-data`; modo `0644`.
- Fecha de modificación: `2026-12-01 11:14:43` (hora local del host).
- SHA-256 previo: `dc663698cc02af0c96b6870b682c2269ce7a35371c69f79b03c31ca7232f4a5b`.

Antes de la operación, Docker reportó el contenedor web en ejecución, la imagen `sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`, y el montaje `/var/ojs-files` desde `/srv/encit/data/revista/test/files` con `RW=true`. MariaDB estaba `running (healthy)`.

Se ejecutó Compose con `--no-deps --force-recreate web`, sin recrear dependencias. La salida confirmó la operación sobre el contenedor `encit-revista-test-web-1`; después quedó `Up`. MariaDB continuó `Up 18 hours (healthy)`, por lo que no fue recreada.

#### Verificación posterior

Después de recrear web se comprobó:

| Comprobación | Resultado |
|---|---|
| PDF en la ruta persistente | Existe |
| Tamaño | `26969 bytes`, sin cambio |
| SHA-256 | `dc663698cc02af0c96b6870b682c2269ce7a35371c69f79b03c31ca7232f4a5b`, idéntico al previo |
| Montaje `/var/ojs-files` | Mismo origen persistente, `RW=true` |
| Contenedor web | `Up` después de la recreación |
| MariaDB | `Up 18 hours (healthy)`, sin recrear |
| HTTPS | `HTTP=200`, `TLS_VERIFY=0` |

La coincidencia exacta del SHA-256 antes y después demuestra que el mismo archivo sobrevivió a la recreación exclusiva del contenedor web. Junto con el montaje bind persistente, esto valida la persistencia de los archivos privados de OJS TEST frente a la recreación del servicio web. No se afirma que se haya probado la pérdida o recuperación ante fallo del host, pérdida del disco ni restauración desde respaldo.

#### Alcance

La operación se limitó al servicio web OJS TEST. No se recreó MariaDB ni el proxy, no se modificó el archivo PDF, no se eliminó el envío de prueba y no se alteró PROD. La comprobación HTTPS terminó con HTTP 200 y verificación TLS correcta mediante la CA interna.

- [x] Registrar tamaño y SHA-256 del PDF antes de la recreación.
- [x] Confirmar el bind mount persistente y su modo lectura/escritura.
- [x] Recrear exclusivamente el servicio web con `--no-deps --force-recreate`.
- [x] Confirmar que el PDF conserva exactamente el mismo tamaño y SHA-256.
- [x] Confirmar que MariaDB permanece saludable y no se recrea.
- [x] Validar HTTPS HTTP 200 con `TLS_VERIFY=0`.
- [x] Evaluar la limpieza del envío y archivo de prueba; la eliminación posterior se registra en la sección 45.10.

### 45.10. Retiro del contexto editorial de prueba y corrección de locale (1-dic-2026)

Después de las pruebas funcionales y de persistencia, se retiró desde la interfaz de administración de OJS TEST el contexto editorial (revista) creado para la prueba. El usuario confirmó que completó la eliminación desde la interfaz. Esta acción retira la revista de prueba; no se documenta como eliminación directa de filas de MariaDB ni como borrado manual de archivos.

Durante la creación de la revista, la interfaz mostró claves de traducción delimitadas por `##` al inicio y al final de algunas cadenas, en lugar de los textos traducidos. Se identificó documentalmente que el problema estaba relacionado con el locale `es_MX` utilizado al crear la revista. El usuario cambió la selección/configuración de idioma de `es_MX` a `es` (español) y reportó el cambio como corrección aplicada.

El cambio de locale y la eliminación del contexto editorial se registran como acciones reportadas por el usuario. No se cuenta en esta actualización con una nueva captura o prueba HTTP que permita afirmar que todas las cadenas de interfaz quedaron traducidas correctamente en todas las vistas. Tampoco se ha inspeccionado de nuevo el volumen privado para determinar si el PDF de prueba identificado en la sección 45.8 fue eliminado por OJS, conservado o quedó huérfano. No borrar manualmente ese archivo sin identificarlo y confirmar la autorización correspondiente.

#### Alcance y estado

- [x] Retirar desde la interfaz OJS TEST el contexto editorial creado para la prueba (confirmación del usuario).
- [x] Cambiar el locale de `es_MX` a `es` para evitar el problema de claves de traducción observado durante la creación (confirmación del usuario).
- [ ] Verificar visualmente las cadenas de interfaz después del cambio de locale.
- [ ] Inspeccionar el almacenamiento privado TEST para determinar el estado del PDF de prueba; no realizar borrado manual sin confirmación.
- [ ] Iniciar el preflight de producción mediante inspecciones de sólo lectura; no iniciar contenedores ni modificar PROD sin autorización específica.


## 12. Reconciliación de manifiestos y repositorios (2-dic-2026)

Este documento conserva los resultados históricos de las inspecciones de TEST. Las
conclusiones de sus secciones iniciales sobre Compose no deben extrapolarse al manifiesto
actual sin identificar primero el repositorio y commit inspeccionados.

### Fuente operativa

El Compose consumido por el flujo de infraestructura reside en Gitea
encit/encit-infrastructure, no en la raíz del repositorio GitHub de documentación
ni en Gitea encit/revista. Rutas relativas a la raíz del repositorio maestro:

- repos/revista/deploy/testing/docker-compose.yml
- repos/revista/deploy/production/docker-compose.yml
- repos/revista/deploy/development/docker-compose.yml
- repos/revista/ci/Jenkinsfile

Checkout Jenkins observado: /srv/encit/data/jenkins/home/workspace/prueba-gitea,
remoto http://gitea:3000/encit/encit-infrastructure.git, rama main,
HEAD a75ab4ed642f7c890098356790ad822661c37ec5. Para PROD, el SHA-256
observado del Compose fue
099b61bb57c18e5bf5abe516f64416bcbe314100341252822862b937bb36cfab.

Gitea encit/revista contiene la implementación de la imagen OJS. GitHub
Lukisimas/encit contiene la documentación y una copia para revisión; no se sincroniza
automáticamente con Gitea ni demuestra qué manifiesto consumió Jenkins.

### Diferencia entre el Compose operativo y la copia del PR

La inspección del checkout Gitea mostró que el Compose PROD usa:

- mariadb:11.8 (tag flotante).
- ${REGISTRY}/encit/ojs:${IMAGE_TAG} para web, worker y scheduler.
- worker y scheduler conectados también a encit_prod_edge.
- La plantilla PROD usa IMAGE_TAG=3.5.0-5-REPLACE_WITH_TESTED_TAG.

En cambio, la copia del Compose PROD presente en el PR GitHub fija MariaDB
11.8.9 por digest y conecta worker/scheduler sólo a ojs_internal, pero
mantiene la referencia de imagen encit/ojs. Esas mejoras del PR no deben
considerarse aplicadas al repositorio operativo ni al host PROD.

### Estado de los hallazgos

| Hallazgo | Gitea operativo inspeccionado | Copia GitHub del PR |
|---|---|---|
| MariaDB por digest | Pendiente | Fijada a 11.8.9 por digest |
| Imagen OJS coincide con artefacto descargado | Pendiente: namespace encit/ojs no coincide con encit/revista | Pendiente |
| Worker/scheduler fuera de edge | Pendiente | Corregido en la copia |
| Etiqueta de OJS 3.5.0-6 | Plantilla aún contiene marcador 3.5.0-5 | Plantilla aún contiene marcador 3.5.0-5 |

La imagen verificada en PROD continúa siendo
git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6, ID/RepoDigest
sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071.
No repetir pruebas DNS/TLS, instalación de CA, login ni pull para ese mismo host,
Registry y digest, salvo que cambien esos componentes o aparezca un error nuevo.

**Regla de trabajo:** antes de proponer correcciones, comparar una sola vez el archivo
del checkout Gitea que consume Jenkins con su copia GitHub y registrar los dos commits
y hashes. Después trabajar únicamente las diferencias reales; no volver a inspeccionar
la estructura del repositorio ni a repetir validaciones de infraestructura ya cerradas.


## 46. Reconciliación de la imagen publicada frente al Jenkinsfile (2-dic-2026)

La diferencia entre la imagen ya descargada en PROD y las referencias que
aparecen en los manifiestos/Jenkinsfile es consecuencia de dos etapas distintas
del trabajo; no debe interpretarse como que Jenkins haya construido una imagen
con otra versión.

### Artefacto efectivamente construido y publicado

La imagen OJS se construyó y validó en TEST desde el repositorio de aplicación
Gitea `encit/revista`, con el paquete oficial **OJS 3.5.0-6**. La imagen local
de validación utilizó la etiqueta `encit/revista:ojs-3.5.0-6-test`.
Una vez validada, se publicó en Gitea Container Registry **sin reconstruirla**
y sin el sufijo local de prueba:

- Referencia publicada: `git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6`.
- Digest/ID: `sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`.
- La publicación conservó el mismo artefacto que ejecutaba el contenedor TEST;
  el digest del Registry coincidió con el ID de imagen local.

La descarga autenticada en PROD comprobó ese mismo ID/RepoDigest. Esta decisión
materializa el principio build-once/promote-many: publicar el artefacto validado,
no reconstruirlo para PROD. El tag local `-test` distingue la referencia local
de validación; su ausencia en la referencia de Registry fue deliberada.

### Por qué no coincide con los archivos del pipeline

El Jenkinsfile del repositorio maestro Gitea `encit/encit-infrastructure`
(raíz del checkout Jenkins, commit
`a75ab4ed642f7c890098356790ad822661c37ec5`) todavía contiene:

- `IMAGE=${REGISTRY}/encit/ojs`, en lugar del namespace publicado
  `encit/revista`.
- `OJS_VERSION='3.5.0-5'`, en lugar del paquete utilizado, OJS `3.5.0-6`.
- Un comando de build con ruta/contexto que no corresponde al checkout
  completo observado, donde el Dockerfile de Revista Xitle está en
  `repos/revista/image/Dockerfile` y su contexto requerido es
  `repos/revista`.

Ese Jenkinsfile es un borrador versionado desfasado y **no fue el mecanismo
que construyó/publicó la imagen que ya se validó**. No hay evidencia de que
un job Jenkins de Revista Xitle haya ejecutado ese pipeline; el job productivo
aún no se ha configurado. La discrepancia es del contrato pendiente del pipeline,
no una discrepancia del contenido del artefacto descargado: la identidad
criptográfica del artefacto publicado está comprobada por el digest anterior.

### Estado y tratamiento

- La referencia real que debe reconocer Compose es
  `git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6`, o preferentemente
  su digest OCI para despliegues inmutables.
- No sustituirla por `encit/ojs` ni reconstruir la imagen en PROD.
- Al implementar el pipeline, alinear namespace, versión y contexto de build
  con el repositorio y Dockerfile reales, y promover exactamente el digest
  validado en TEST.
- La imagen está descargada en PROD, pero no se han iniciado contenedores
  OJS/MariaDB ni se ha desplegado la aplicación.


## 47. Fuente exacta de la construcción: repositorio de aplicación (2-dic-2026)

Se precisa la procedencia del artefacto para evitar que el Jenkinsfile reproduzca
una construcción distinta:

- Repositorio fuente del build validado: Gitea `encit/revista`.
- Rama observada: `feature/ojs-3.5-dockerfile`.
- Commit de aplicación registrado: `c8ffebc`
  (`Build hardened OJS 3.5.0-6 Docker image`).
- Archivos transmitidos al contexto de build según el registro operativo:
  `Dockerfile` y `docker/php/encit-ojs.ini`.
- Artefacto resultante publicado y descargado:
  `git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6`,
  digest `sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`.

El repositorio maestro Gitea `encit/encit-infrastructure` contiene además
`repos/revista/image/Dockerfile`, cuyo SHA-256 registrado es
`408593441b6c5a35ebb488b08b660dec1eee6eba760736e467c4e74598be2d67`.
La existencia de ese archivo no demuestra que haya sido la fuente del build
publicado ni que sea idéntico al Dockerfile del repositorio de aplicación.

**Corrección necesaria al diseño del pipeline:** el Jenkinsfile está alojado
en `encit-infrastructure`, pero debe obtener de forma explícita el código
fuente desde `encit/revista`, fijar y registrar la rama/tag y SHA de ese
checkout, y construir desde ese árbol. No debe limitarse a cambiar la ruta del
Dockerfile dentro del repositorio maestro. La rama `feature/ojs-3.5-dockerfile`
y el commit `c8ffebc` identifican el origen histórico del artefacto validado;
antes de automatizar releases debe definirse una referencia de aplicación
apta para promoción, sin tratar automáticamente una rama feature como release.

Esta distinción es necesaria para preservar la reproducibilidad y la trazabilidad
del digest ya publicado. No se reconstruyó la imagen ni se modificó Gitea como
parte de esta documentación.


## 48. Pipeline Jenkins main-only y publicación del digest OJS 3.5.0-6 (2–3-dic-2026)

Esta sección complementa los antecedentes de las secciones 46 y 47. Aquellas secciones describen correctamente el origen manual/histórico del primer artefacto validado y el Jenkinsfile desfasado que entonces existía; no deben borrarse ni reinterpretarse como si el pipeline posterior ya hubiera estado operativo en ese momento.

### Evolución versionada en Gitea

En el repositorio maestro `encit/encit-infrastructure`, rama `main`, se registraron estos cambios:

- `38537b1fe16d2416c596c72e16f16ef9b81d4992`: DEV/TEST pasaron a recibir una referencia completa mediante `OJS_IMAGE`.
- `4d229639c919503ec33747fa79db93af98a244ef`: se sustituyó el flujo previo por un pipeline de construcción/publicación limitado a `main`; el checkout del código de aplicación se realiza desde Gitea `encit/revista`, rama `main`.
- `5732e104299b9ddcbd55e0c23045edac00290611`: corrección de la comprobación literal de la versión OJS en el Dockerfile.
- `ff4f644a5e0ac1f4b680ae01bb1923dc71b2814e`: corrección de detección de rama para Jenkins multibranch (`main` / `origin/main`).
- `82f5ae5290e30e8f9f70d85de37f650d51843a68`: cambio a la credencial de lectura `gitea-jenkins-app-read` para el checkout de aplicación.
- `f83f0e64ecab8ecdfd104fbf713bc8c723883ccf`: actualización del digest de imagen en la plantilla PROD.

El HEAD reportado de `main` en `encit/encit-infrastructure` fue `f83f0e6`, sincronizado con `origin/main`.

### Alcance del pipeline

El Jenkinsfile construye desde el checkout independiente de `encit/revista`, valida el Dockerfile/INI y la versión `3.5.0-6`, ejecuta smoke tests de imagen, publica la imagen al Container Registry, la vuelve a descargar para verificar su disponibilidad/digest y archiva `release-manifest.json` con la procedencia de la aplicación y del artefacto.

Las credenciales se referencian por sus IDs de Jenkins: `gitea-jenkins-app-read` para checkout y `gitea-registry` para Registry. No se documentan valores secretos.

El pipeline ya no realiza despliegues automáticos a DEV, TEST o PROD. Tampoco ejecuta Compose, migraciones ni aprobación de liberación productiva. Por tanto, su éxito acredita construcción y publicación, no despliegue de la aplicación.

### Resultado del job y digest publicado

El usuario reportó el job Jenkins `revista-xitle` como `SUCCESS`, con build, smoke tests, push, pull, inspección del digest y archivo del manifiesto completados.

Digest de la imagen publicada:

```text
git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13
```

El commit `f83f0e6` fijó esa referencia en `repos/revista/deploy/production/.env.example`. No se compartió el contenido del manifiesto archivado ni el SHA de aplicación que consumió exactamente ese build; esos datos quedan sin afirmar en esta documentación.

### Relación con la instalación PROD

El digest se utilizó después como referencia de imagen descargada en el host PROD. La descarga, la generación de configuración, el preflight y el inicio autorizado de servicios son hitos operativos separados. El resultado Jenkins no los ejecuta ni los autoriza.

