# Bootstrap de Let's Encrypt para Xitle

## Estado previo confirmado

Al 26 de noviembre de 2026, se confirma por información del administrador de ENCiT que el registro DNS público `xitle.encit.unam.mx` ya fue creado y apunta a la IP WAN de OPNsense (`132.247.168.166`).

Esta confirmación documenta el estado reportado; no sustituye las pruebas técnicas desde un resolver externo ni la comprobación de conectividad TCP/80 desde Internet. Antes de solicitar el certificado, comprobar también que no exista un registro AAAA publicado que dirija a una ruta IPv6 no funcional.

## Condiciones previas para emitir

- Registro público A `xitle.encit.unam.mx -> 132.247.168.166` creado (confirmado por el administrador).
- Resolución A comprobada desde dos resolvers públicos (Cloudflare `1.1.1.1` y Google `8.8.8.8`), ambos devuelven `132.247.168.166`.
- Consulta AAAA realizada desde Cloudflare; no se observó registro AAAA publicado.
- NAT TCP/80 en OPNsense dirigido al servidor de producción `10.129.101.2`.
- Regla de firewall WAN que permita TCP/80 hacia el destino NAT.
- TCP/80 disponible en el host de producción para Certbot standalone.
- Docker y el stack de producción configurados.
- Directorio `/srv/encit/platform/production/letsencrypt` existente y accesible por root.
- Correo administrativo válido para avisos de Let's Encrypt.

La publicación DNS y el NAT son funciones distintas: que el nombre resuelva a la WAN no demuestra por sí solo que el puerto 80 llegue al servidor.

## Evidencia de validación

El intento de comprobación desde el entorno de trabajo del 26 de noviembre de 2026 no fue concluyente: el resolver de ese entorno no pudo resolver el nombre y tampoco se pudieron establecer conexiones salientes directas a la IP WAN. Esto no demuestra una falla en DNS, OPNsense o producción. Registrar las pruebas repetidas desde una estación externa en `docs/15_VALIDACION_PUBLICA_XITLE.md` antes de ejecutar Certbot.

## Comprobaciones DNS previas

Desde un equipo externo o desde una estación con acceso a Internet:

```bash
dig +short A xitle.encit.unam.mx @1.1.1.1
dig +short A xitle.encit.unam.mx @8.8.8.8
dig +short AAAA xitle.encit.unam.mx @1.1.1.1
```

El resultado A esperado es `132.247.168.166`. Si la consulta AAAA devuelve una dirección, validar que IPv6 esté publicado y encaminado correctamente antes de continuar.

La prueba definitiva de HTTP-01 requiere que Let's Encrypt pueda alcanzar el puerto TCP/80 público y que OPNsense lo traduzca hasta el host de producción.

## Emisión inicial mediante HTTP-01 webroot

El método vigente es **HTTP-01 con webroot**. No requiere detener Nginx: Certbot escribe el token en el directorio compartido y el proxy lo sirve en HTTP/80. La imagen de Certbot debe ejecutarse fijada por digest, no mediante una etiqueta mutable.

Imagen obtenida en producción el 1-dic-2026:
- Referencia inmutable: `certbot/certbot@sha256:c5698da859429ccee0fcc299a8000368198222d1f9e789ab6e388b491e8ce06d`.
- ID local: `sha256:c5698da859429ccee0fcc299a8000368198222d1f9e789ab6e388b491e8ce06d`.
- Plataforma: `linux/amd64`.

Rutas y permisos comprobados:
- Estado persistente Certbot: `/srv/encit/platform/production/letsencrypt`, `root:root`, modo `0700`.
- Webroot compartido: `/srv/encit/platform/production/acme-webroot`; Nginx lo monta en `/var/www/certbot` como sólo lectura (`RW=false`).
- El subdirectorio `.well-known/acme-challenge` se prepara con modo `0755`; los archivos de desafío se publican con modo `0644`.

### Preflight HTTP-01 desde Internet (1-dic-2026)

El administrador creó el archivo de prueba `acme-webroot/.well-known/acme-challenge/encit-http01-preflight-20261201`, con contenido `encit-http01-webroot-ok`, propietario `root:root`, modo `0644`. El directorio `acme-webroot/.well-known/acme-challenge` quedó como `root:root`, modo `0755`.

- `docker exec encit-production-platform-proxy-1 nginx -t`: sintaxis correcta y prueba exitosa.
- Desde una estación externa, `curl.exe -i http://xitle.encit.unam.mx/.well-known/acme-challenge/encit-http01-preflight-20261201` devolvió `HTTP/1.1 200 OK`.
- El cuerpo recibido fue exactamente `encit-http01-webroot-ok`.

**Conclusión:** está validado el recorrido HTTP-01 webroot desde Internet hasta el archivo servido por Nginx. Esto valida el mecanismo de publicación del challenge, pero no equivale a una emisión real ni garantiza por sí solo que Let's Encrypt haya completado una validación ACME.

### Comando de emisión preparado; no ejecutado

Una vez autorizado expresamente emitir, sustituir el correo administrativo y ejecutar desde producción:

```bash
sudo docker run --rm \
  -v /srv/encit/platform/production/letsencrypt:/etc/letsencrypt \
  -v /srv/encit/platform/production/acme-webroot:/var/www/certbot \
  certbot/certbot@sha256:c5698da859429ccee0fcc299a8000368198222d1f9e789ab6e388b491e8ce06d \
  certonly --webroot -w /var/www/certbot \
  --preferred-challenges http \
  -d xitle.encit.unam.mx \
  --email <CORREO_ADMINISTRADOR> \
  --agree-tos --no-eff-email --non-interactive
```

Después de una emisión real satisfactoria, comprobar que existan y no estén vacíos:
```bash
sudo test -s /srv/encit/platform/production/letsencrypt/live/xitle.encit.unam.mx/fullchain.pem
sudo test -s /srv/encit/platform/production/letsencrypt/live/xitle.encit.unam.mx/privkey.pem
```

No habilitar HTTPS/443 ni modificar el vhost TLS hasta validar ambos archivos y preparar los montajes de certificado en Nginx. No ejecutar todavía este comando: la solicitud actual cubre la preparación y el preflight, no la emisión.

## Renovación mediante webroot

La renovación conservará el método webroot registrado por Certbot y podrá ejecutarse sin detener el proxy. El contenedor de renovación debe montar el mismo estado de Certbot y el mismo webroot; utilizar la misma imagen fijada por digest:

```bash
sudo docker run --rm \
  -v /srv/encit/platform/production/letsencrypt:/etc/letsencrypt \
  -v /srv/encit/platform/production/acme-webroot:/var/www/certbot \
  certbot/certbot@sha256:c5698da859429ccee0fcc299a8000368198222d1f9e789ab6e388b491e8ce06d \
  renew --dry-run
```

La prueba `renew --dry-run` y una emisión real deben completarse antes de automatizar. La futura tarea programada deberá registrar salida/código de retorno y, si el certificado se renueva, validar y recargar Nginx de forma controlada. No instalar todavía un timer automático.

## Estado del diseño y pendientes

- DNS público A creado y apuntando a la WAN de OPNsense, confirmado por el administrador.
- Resolución A confirmada desde Cloudflare y Google; ambos devuelven `132.247.168.166`.
- Consulta AAAA a Cloudflare sin registro AAAA en la respuesta.
- Pendiente probar llegada de TCP/80 desde Internet hasta producción.
- Compose monta el estado de Certbot en el proxy como solo lectura.
- El vhost referencia el certificado en `/etc/letsencrypt/live/xitle.encit.unam.mx/`.
- El método vigente de emisión/renovación es HTTP-01 webroot; no requiere detener el proxy. El preflight público está validado, pero la emisión real y la renovación de prueba siguen pendientes.
- No se ha ejecutado Certbot ni se ha instalado el certificado.


## Auditoría del repositorio antes del primer despliegue

**Fecha:** 26 de noviembre de 2026  
**Rama revisada:** `docs/storage-xitle-hostnames`.

Se inspeccionaron `repos/infrastructure/production/docker-compose.yml`, la configuración Nginx de producción, los virtual hosts, `repos/infrastructure/bootstrap/prepare-production-host.sh` y el stack OJS `repos/revista/deploy/production/`.

### Configuración encontrada

- El Compose de infraestructura define el servicio `proxy` con Nginx `1.30.4`, publica TCP/80 y TCP/443 y monta la configuración de Nginx, los certificados institucionales y el estado de Certbot.
- El estado de Certbot se monta en el proxy desde `/srv/encit/platform/production/letsencrypt` como solo lectura.
- El virtual host `xitle.encit.unam.mx` redirige HTTP a HTTPS y referencia `fullchain.pem` y `privkey.pem` de Certbot.
- El upstream de Xitle es `revista-prod-web:80`.
- El stack OJS declara el alias `revista-prod-web` para su servicio `web` en la red externa `encit_prod_edge`; MariaDB, worker y scheduler permanecen en la red interna OJS.
- El `.env.example` de producción establece `PUBLIC_BASE_URL=https://xitle.encit.unam.mx` y rutas persistentes en SSD (`/srv/encit/data/revista/prod`) y RAID de datos (`/data/encit/data/revista/prod`). Contiene valores de ejemplo que deben sustituirse fuera de Git; no es un archivo de secretos utilizable directamente.
- El bootstrap `prepare-production-host.sh` valida el montaje `/data` contra el UUID esperado, comprueba Docker, la identidad operativa `deploy`, la pertenencia de `deploy` al grupo `docker`, la identidad `www-data` 33:33, crea directorios y la red Docker `encit_prod_edge`. Requiere ejecutarse como root y falla si sus precondiciones no se cumplen.

### Dependencias y pendientes identificados

- El host debe tener Docker Engine y Compose plugin funcionales; la salida `ss` no demuestra por sí sola su instalación ni el estado del daemon.
- Antes de ejecutar el bootstrap deben verificarse las precondiciones de usuario/grupo `deploy`, grupo `docker` e identidad `www-data` 33:33. No se debe crear ni modificar automáticamente el acceso SSH de `deploy` sin decisión administrativa.
- La red externa `encit_prod_edge` debe existir antes de levantar el proxy y OJS; el bootstrap la crea si no existe.
- El stack OJS debe desplegarse con un `.env` real, seguro y fuera de Git, imagen aprobada en TEST y credenciales/llaves generadas. El `.env.example` no debe copiarse sin sustituir los marcadores.
- El proxy referencia el certificado de Xitle. Por ello, no debe levantarse con el vhost HTTPS activo antes de que Certbot haya emitido ambos archivos requeridos. La guía contempla detener el proxy, emitir por HTTP-01 standalone y volver a levantarlo sólo tras validar los archivos.
- La guía de Certbot sigue pendiente de ejecución real. No se ha ejecutado Certbot, no se ha iniciado el proxy ni OJS y no se ha probado la llegada pública de TCP/80 con un listener activo.

**Estado de la auditoría:** los archivos necesarios para proxy, virtual host y stack OJS están presentes en Git y sus referencias de red/alias coinciden. Esto acredita preparación del repositorio, no instalación ni funcionamiento en producción. No se realizaron cambios en el servidor, OPNsense ni servicios.


### Validación de precondiciones del host de producción

**Fecha:** 26 de noviembre de 2026.

El administrador ejecutó las comprobaciones de versiones/estado de Docker, cuentas y grupos requeridos por `prepare-production-host.sh`. Resultado:

- Docker Engine `29.7.2` instalado.
- Docker Compose `v5.5.0` disponible.
- Servicio `docker` en estado `active`.
- Usuario `deploy`: UID/GID `1001:1001`, shell `/bin/bash`.
- Grupo `deploy`: GID `1001`.
- Grupo `docker`: GID `989`; `deploy` pertenece a dicho grupo.
- Usuario/grupo `www-data`: UID/GID `33:33`, coincide con la identidad esperada por la imagen OJS.

**Conclusión:** se satisfacen las precondiciones de Docker y de identidad de `deploy`/`www-data` verificadas en esta etapa. Esta validación no ejecuta el bootstrap ni comprueba todavía las demás precondiciones que el script consulta (montaje y UUID de `/data`, existencia de rutas, red Docker, entre otras). No se realizaron cambios en el servidor.


### Validación de montaje y estado inicial de rutas/red

**Fecha:** 26 de noviembre de 2026.

El administrador confirmó en el host de producción:

- `/data` es punto de montaje activo, origen `/dev/sdb1`, filesystem `ext4`, UUID `5d642b08-fac8-48fa-8f9b-5976c66af37c`, coincidente con `EXPECTED_DATA_UUID` del bootstrap.
- La red Docker externa `encit_prod_edge` todavía no existe. El script `prepare-production-host.sh` contempla crearla si falta.
- Los directorios `/srv/encit`, `/srv/encit/platform` y `/data/encit` todavía no existen, consistente con el estado previo al bootstrap; el script contempla crearlos.

**Conclusión:** montaje y estado inicial de rutas/red son compatibles con la ejecución prevista del bootstrap. La red y los directorios no se crearon manualmente. No se ha ejecutado todavía el script ni se han iniciado servicios.


### Corrección del bootstrap: creación de directorios de respaldos

**Fecha:** 26 de noviembre de 2026.

Durante la ejecución manual del bootstrap en producción, el administrador reportó:

`install: missing destination file operand after '/data/encit/backups/web/prod'`.

La inspección del bloque correspondiente identificó que el comando usaba `install` sin la opción `-d`. En ese modo, `install` espera un archivo de origen y un destino; para crear un directorio con propietario, grupo y modo debe utilizarse `install -d`.

Se corrigió `repos/infrastructure/bootstrap/prepare-production-host.sh` en la rama `docs/storage-xitle-hostnames`:

```bash
install -d -o "$DEPLOY_USER" -g "$DEPLOY_GROUP" -m 0700 \\
  "$DATA_ROOT/backups/$app/prod"
```

La corrección quedó registrada en el commit `33c541a67652664dbfffc1b396d342104832d3e4`.

**Estado de producción:** la ejecución anterior se interrumpió al encontrar el error. No asumir que el bootstrap terminó ni que todos los directorios/red quedaron creados. Antes de reintentar, actualizar la copia del repositorio en producción a este commit y revisar el estado parcial de las rutas. El administrador ejecutará manualmente el script actualizado. No se ejecutó ningún comando remoto ni se modificó el servidor desde esta actualización documental.


### Inspección del estado parcial tras la primera ejecución

**Fecha:** 26 de noviembre de 2026.

Después de actualizar el script corregido en producción, el administrador inspeccionó las rutas sin modificarlas. Se observó:

- En SSD, existen los directorios base `/srv/encit/{platform/production,apps,data,config}`, los subdirectorios `apps/{web,siia,revista,cursos,moodle}/prod`, los directorios `data/{web,siia,revista,cursos,moodle}/prod` y `platform/production/letsencrypt`.
- El directorio de Certbot aparece como `root:root`, modo `0700`, conforme al diseño.
- En RAID, existen `/data/encit/{data,backups,archives}` y `/data/encit/data/web/prod`.
- No se observaron aún directorios `/data/encit/backups/<app>/prod` ni los directorios de datos RAID de las otras aplicaciones.
- La red Docker `encit_prod_edge` continúa sin existir.

**Interpretación:** el primer intento se interrumpió durante la primera iteración del bucle de respaldos (aplicación `web`), al ejecutar `install` sin `-d`. Los directorios listados antes de ese punto quedaron creados; las operaciones posteriores del script no se completaron. La inspección no detectó ni modificó servicios o contenedores.

Los directorios ya existentes no deben eliminarse. El bootstrap corregido utiliza `install -d` para crear directorios y establecer sus modos/propietarios; puede volver a recorrer las rutas previstas. La red externa se creará al final si aún no existe.

**Pendiente:** repetir manualmente el bootstrap ya actualizado y revisar su salida completa. Después, verificar estructura, propietarios/permisos y red. No se ha desplegado OJS ni el proxy y no se ha ejecutado Certbot.


### Ejecución del bootstrap corregido

**Fecha:** 26 de noviembre de 2026.

El administrador informó que la segunda ejecución del script actualizado produjo el mensaje final esperado:

`Host de producción preparado. Usuario deploy validado; respaldos propiedad de deploy:deploy (0700).`

Esto indica que el script alcanzó su finalización sin reportar errores. La ejecución creó/completó las rutas previstas y creó la red Docker externa `encit_prod_edge` si no existía.

**Alcance de la evidencia:** el mensaje final es el resultado reportado por el administrador; todavía falta una inspección independiente de directorios, propietarios, modos y configuración de la red. No implica que OJS, MariaDB, el proxy o Certbot estén desplegados o funcionando.

**Siguiente verificación:** inspeccionar los directorios de SSD y RAID, confirmar que todos los directorios de respaldo son `deploy:deploy` con modo `0700`, revisar los permisos de los directorios OJS con UID/GID `33:33` y confirmar que `encit_prod_edge` existe como red bridge local. No iniciar contenedores en esta etapa.


### Verificación posterior del bootstrap

**Fecha:** 26 de noviembre de 2026. El administrador ejecutó las comprobaciones de red y persistencia en producción y reportó:

**Red Docker `encit_prod_edge`:**
- Existe, con driver `bridge`, scope `local`, IPv4 habilitado e IPv6 deshabilitado.
- Subred asignada automáticamente por Docker: `172.18.0.0/16`, gateway `172.18.0.1`.
- No tenía contenedores conectados al momento de la inspección.
- Docker reportó tres direcciones IP en uso en el pool, aunque no se identificaron contenedores asociados a esta red en el resultado.
- ID: `89d355392b31b99f2d91334c9153da8205c0af5d41b71491a5aa8cc4406e7095`.

**Directorios de respaldos:**
- Existen los cinco directorios `web`, `siia`, `revista`, `cursos` y `moodle`, cada uno bajo `/data/encit/backups/<app>/prod`.
- Todos pertenecen a `deploy:deploy` y tienen modo `0700`.

**Persistencia OJS:**
- `/srv/encit/data/revista/prod/config` y `cache`: `www-data:www-data`, modo `0750`.
- `/srv/encit/data/revista/prod/mariadb`: `root:root`, modo `0750`; corresponde al directorio preparado antes del primer arranque de MariaDB.
- `/data/encit/data/revista/prod/files` y `public`: `www-data:www-data`, modo `0750`.
- Los directorios padre `/data/encit/data/revista` y `prod` pertenecen a `root:www-data`, modo `0750`, permitiendo traversal al grupo de servicio sin escritura.

**Estructura RAID adicional:** existen los directorios de datos de `web`, `siia`, `cursos` y `moodle`; `moodledata` está creado bajo `/data/encit/data/moodle/prod`.

**Conclusión:** la estructura, propietarios y modos reportados coinciden con el diseño del bootstrap. La red externa requerida por los Compose está creada. Esta comprobación no valida conectividad de contenedores ni despliegue de servicios; la red estaba vacía en la inspección. Antes de desplegar, conviene comprobar que `172.18.0.0/16` no se solape con redes Docker existentes, VPN o rutas institucionales. No se iniciaron contenedores ni se modificaron reglas de red.

## Requisito de renovación automática y estado inicial observado (1-dic-2026)

Se reafirma como requisito de producción que el certificado público Let's Encrypt de xitle.encit.unam.mx se renueve automáticamente durante su ciclo de vida, sin depender de una renovación manual cada tres meses. La automatización deberá intentar la renovación con anticipación al vencimiento (los certificados tienen una vigencia aproximada de 90 días; no es necesario esperar al día 90), comprobar el resultado y recargar/reiniciar de forma controlada el proxy para que utilice el certificado renovado.

En la inspección de sólo lectura del host de producción recibida el 1-dic-2026 se observó:

- El directorio /srv/encit/platform/production/letsencrypt existe y tiene propietario root:root, modo 0700.
- certbot y python3-certbot-nginx no aparecen como paquetes instalados en la consulta dpkg-query.
- No hay unidades certbot* instaladas ni temporizadores Certbot registrados.
- Nginx no está instalado/activo como servicio del host (systemctl reportó inactive y not-found).
- No había contenedores Docker en ejecución ni detenidos.
- No se encontraron archivos dentro del directorio preparado de Let's Encrypt en la búsqueda realizada.

**Estado:** no se ha instalado Certbot, no se ha emitido el certificado y no existe aún una renovación automática configurada. La inspección no realizó cambios.

La guía de emisión usa actualmente Certbot en contenedor y desafío HTTP-01 standalone, que requiere disponer temporalmente del puerto TCP/80. La automatización deberá contemplar ese conflicto con el proxy: detenerlo de forma segura, ejecutar certbot renew, restaurar el proxy incluso ante error y validar/recargar Nginx sólo cuando corresponda. Antes de implementar ese mecanismo deben quedar comprobados DNS público, NAT y acceso entrante TCP/80. No se debe confundir el requisito de renovación automática con una implementación ya instalada.
## Autorización para preparar el proxy inverso de producción (1-dic-2026)

El administrador autorizó preparar el proxy inverso en el host `produccion` (`10.129.101.2`). La autorización cubre el trabajo de preparación del proxy; no autoriza desplegar OJS/MariaDB, cambiar DNS, modificar reglas de OPNsense ni emitir todavía el certificado público.

Antes de instalar, crear o iniciar el servicio se requiere inspeccionar el estado actual del host: directorios y archivos Compose existentes, red Docker `encit_prod_edge`, redes/rutas que pudieran solaparse, puertos TCP 80/443, configuración del firewall local y reglas de publicación existentes. La configuración debe mantener la base de datos sin puertos publicados y utilizar la red perimetral de producción.

El certificado Let's Encrypt y su renovación automática siguen pendientes. No iniciar un listener público HTTP/HTTPS ni solicitar el certificado hasta validar la configuración del proxy, el mecanismo HTTP-01 y la ruta entrante desde Internet. El resultado DNS observado hasta ahora es A `132.247.168.166`; para AAAA no se observó respuesta AAAA y PowerShell mostró únicamente el SOA de `unam.mx` en Authority, sin exponer RCODE.

**Estado de ejecución:** autorización recibida; inspección previa pendiente. No se afirma que el proxy esté instalado, configurado o iniciado.
## Inspección inicial del host para preparar el proxy (1-dic-2026)

Se recibió una inspección de sólo lectura en `produccion` (`10.129.101.2`):

- Interfaz de producción `ens15f0` UP con `10.129.101.2/28`; ruta por defecto vía `10.129.101.1`. Las otras interfaces físicas mostradas están DOWN.
- Docker está activo. `docker ps -a` no mostró contenedores.
- Redes Docker: `bridge` (`172.17.0.0/16`), `encit_prod_edge` (`172.18.0.0/16`), `host` y `none`.
- `encit_prod_edge` existe desde el 26-nov-2026, driver bridge, gateway `172.18.0.1`, sin contenedores adjuntos en la inspección. Docker reportó `IPsInUse=3` y `DynamicIPsAvailable=65533`; no se asignaron IPs a contenedores.
- El bridge `br-89d355392b31` apareció DOWN. No se encontró Compose YAML bajo `/srv/encit/platform` ni `/srv/encit/apps` en la búsqueda ejecutada; el árbol `/srv/encit/platform/production` sólo mostró el directorio `letsencrypt` (`root:root`, `0700`).
- No había listeners TCP/80 ni TCP/443.
- En iptables se observó `INPUT ACCEPT`, `FORWARD DROP`, cadena `DOCKER-USER` vacía, salto de `FORWARD` a `DOCKER-USER` y `DOCKER-FORWARD`, y reglas MASQUERADE para `172.17.0.0/16` y `172.18.0.0/16`.
- La primera consulta Docker sin `sudo` falló por permisos sobre `/var/run/docker.sock`; la segunda inspección con `sudo` sí obtuvo la información anterior.

**Evaluación y límites:** la red perimetral prevista ya existe y está vacía; no es necesario crearla de nuevo. La coincidencia de `172.18.0.0/16` con la red perimetral TEST se produce en hosts distintos y, por sí sola, no demuestra un conflicto de enrutamiento; deben evitarse rutas/peering entre ambas redes y revisar rutas institucionales antes de conectar redes. El contador IPAM reporta tres IPs en uso aunque no hay contenedores adjuntos, por lo que conviene aclararlo con `docker network inspect`/estado de bridge antes de depender de IPs estáticas; no es evidencia de contenedores activos.

**Siguiente paso controlado:** preparar los archivos Compose y Nginx del proxy sin iniciar el contenedor ni publicar puertos todavía. La configuración inicial deberá permitir validar HTTP-01 por webroot y servir únicamente el challenge/una respuesta temporal hasta que exista el certificado; activar HTTPS y redirección HTTP→HTTPS sólo después de emitir y validar el certificado. No se modificaron reglas de firewall/NAT ni se iniciaron servicios durante esta inspección.
## Segunda inspección previa del proxy de producción (1-dic-2026)

Se recibió la siguiente salida adicional de sólo lectura:

- `docker image ls --digests` no mostró imágenes locales; `nginx:1.30.4` no existe localmente (`No such image`). Por tanto, el proxy no puede arrancar todavía con esa referencia sin obtener primero la imagen desde un registro y verificar su identidad/digest.
- `/srv/encit/platform/production` es `root:root` con permisos `0755`; `letsencrypt` es `root:root` con permisos `0700`.
- `/` está en `/dev/sda2` ext4, 415G, 392G disponibles; `/data` está en `/dev/sdb1` ext4, 66T, 62T disponibles. Ambos montajes aparecen presentes.
- La tabla de rutas muestra `172.18.0.0/16` únicamente en `br-89d355392b31` (linkdown), además de la red institucional `10.129.101.0/28` y la ruta por defecto vía `10.129.101.1`. No aparecen rutas para `172.19.0.0/16`, `172.20.0.0/16` o `172.21.0.0/16`.
- `nft list ruleset` refleja las tablas Docker administradas por `iptables-nft`: `INPUT ACCEPT`, `FORWARD DROP`, cadenas `DOCKER-USER` vacía y reglas de aislamiento entre interfaces Docker. La tabla NAT sólo contiene las reglas MASQUERADE de `172.17.0.0/16` y `172.18.0.0/16`; las cadenas de publicación Docker están vacías. No se observan reglas NAT de publicación para puertos 80/443.

**Decisión de preparación:** mantener `encit_prod_edge` y no modificar firewall/NAT manualmente. Antes de crear el proxy debe obtenerse la imagen `nginx:1.30.4` desde un registro accesible y registrar/verificar su digest. La configuración inicial se diseñará para HTTP en puerto 80 y para servir el challenge ACME mediante webroot compartido con Certbot; este método evita tener que detener Nginx para cada renovación, a diferencia del modo standalone descrito como alternativa en la guía anterior. HTTPS/443 y la redirección a HTTPS quedarán deshabilitados hasta que exista un certificado válido. La accesibilidad entrante desde Internet y la ruta NAT siguen sin estar demostradas.

**Estado:** únicamente inspecciones. No se descargaron imágenes, no se crearon archivos, no se publicaron puertos, no se tocaron reglas de firewall/NAT y no se iniciaron servicios.
## Validación de conectividad saliente a Docker Hub (1-dic-2026)

En `produccion`, `getent ahosts registry-1.docker.io` y `getent ahosts auth.docker.io` devolvieron direcciones IPv4 e IPv6. La petición HTTPS a `https://registry-1.docker.io/v2/` respondió `HTTP=401 TLS_VERIFY=0`.

**Interpretación:** DNS y conectividad HTTPS/TLS al endpoint del Registry funcionan desde el host. El HTTP 401 en `/v2/` es la respuesta esperada del endpoint sin autenticación y confirma que el servicio respondió. Esto no valida aún la descarga de capas ni la autenticación de Docker Hub.

**Siguiente paso:** descargar explícitamente `nginx:1.30.4` en el host y verificar la referencia, ID y digest local antes de crear archivos o iniciar el proxy. No se descargó ninguna imagen durante esta prueba.

## Descarga y verificación local de la imagen Nginx (1-dic-2026)

El administrador ejecutó la descarga de `nginx:1.30.4` en el host de producción y posteriormente inspeccionó la imagen local. Resultado reportado:

- Referencia: `nginx:1.30.4`.
- ID local: `sha256:d5792f71a9496b833bc08ea834a758c46e2b6a6306c10f4be926f38a656cdc1c`.
- RepoDigest: `nginx@sha256:d5792f71a9496b833bc08ea834a758c46e2b6a6306c10f4be926f38a656cdc1c`.
- Uso de disco reportado por Docker: 252 MB.
- Tamaño de contenido reportado: 68.9 MB.

**Interpretación:** la imagen Nginx está disponible localmente en producción y su ID/digest quedaron identificados. Esto elimina la dependencia de descargar esa referencia al crear el contenedor, pero no valida todavía su configuración, arquitectura/plataforma objetivo, ni el funcionamiento del proxy.

**Alcance:** no se creó ni inició ningún contenedor, no se publicaron puertos y no se modificaron reglas de firewall/NAT. El certificado público y la ruta entrante desde Internet siguen pendientes.

### Metadatos de plataforma y arranque

La inspección adicional de la imagen reportó:

- Sistema operativo: `linux`.
- Arquitectura: `amd64`.
- Variante: vacía/no especificada.
- Usuario configurado en la imagen: vacío (sin `USER` explícito).
- Entry point: `/docker-entrypoint.sh`.
- Comando predeterminado: `nginx -g 'daemon off;'`.

**Interpretación:** la imagen descargada corresponde a Linux sobre AMD64, compatible con la arquitectura reportada para el host. El entrypoint ejecuta el script oficial de inicialización de la imagen y el proceso predeterminado mantiene Nginx en primer plano. Estos metadatos no sustituyen la validación de configuración, volúmenes, red ni funcionamiento del proxy.

## Preparación versionada del proxy Nginx para HTTP-01 (1-dic-2026)

Se prepararon en la rama documental del PR #1 los siguientes archivos de producción:

- `repos/infrastructure/production/docker-compose.yml`: servicio Nginx fijado a la imagen local `nginx:1.30.4@sha256:d5792f71a9496b833bc08ea834a758c46e2b6a6306c10f4be926f38a656cdc1c`; publicación prevista únicamente de TCP/80; montaje de configuración en sólo lectura; webroot ACME montado en sólo lectura dentro de Nginx; conexión a la red externa existente `encit_prod_edge`.
- `repos/infrastructure/production/proxy/nginx.conf`: configuración base con ocultamiento de versión, límite de carga de 256 MiB y logs de acceso/error.
- `repos/infrastructure/production/proxy/conf.d/xitle.encit.unam.mx.conf`: vhost HTTP de `xitle.encit.unam.mx`; responde al desafío `/.well-known/acme-challenge/` desde `/var/www/certbot`, devuelve HTTP 503 para el resto del sitio durante la fase preparatoria y rechaza hostnames no configurados con 444.

El vhost incluye los encabezados de seguridad comunes desde `proxy/security/headers.conf`. La configuración no monta aún el estado de Certbot en Nginx, no habilita TLS/443 ni redirige HTTP a HTTPS. Esto evita que Nginx dependa de archivos de certificado inexistentes y mantiene el sitio fuera de servicio hasta completar el despliegue autorizado de OJS y la emisión/validación del certificado. Certbot deberá montar el mismo webroot con permisos de escritura; el proxy sólo lo lee.

**Límite de ejecución:** los archivos se actualizaron en GitHub, rama `docs/storage-xitle-hostnames`, como plantillas versionadas. Aún no se han creado en el host `produccion`, no se ha ejecutado `docker compose config` ni `nginx -t`, no se ha creado ni iniciado el contenedor, y no se ha publicado realmente TCP/80. El Compose declara el mapeo 80:80, que sólo tendrá efecto cuando se autorice y ejecute la creación del contenedor. No se modificaron firewall, NAT, DNS ni OPNsense.

**Próxima etapa:** transferir estos archivos al host mediante creación controlada, crear el directorio webroot ACME, validar la configuración con la imagen Nginx local y `docker compose config`, y revisar los permisos. No ejecutar `docker compose up` hasta autorización expresa y validación de acceso entrante/NAT.


## Validación estática de Compose y Nginx en producción (1-dic-2026)

Después de materializar en el host de producción los archivos de configuración preparados en esta rama, el administrador ejecutó las validaciones sin iniciar el servicio:

- `sudo docker compose config --quiet` terminó correctamente y reportó `Compose: sintaxis válida`.
- Se ejecutó un contenedor efímero de la imagen Nginx fijada por digest, con la configuración y los directorios montados en sólo lectura y `--network none`, invocando `nginx -t`.
- Nginx informó `syntax is ok` y `test is successful`.

**Conclusión:** la definición Compose puede ser interpretada por Docker Compose y la configuración Nginx supera su comprobación sintáctica con la imagen seleccionada. La prueba Nginx se ejecutó aislada, sin red y sin mantener un contenedor de servicio.

**Alcance y pendientes:** estas pruebas no arrancan el proxy, no publican TCP/80, no prueban el challenge HTTP-01 desde Internet, no validan NAT/firewall ni emiten el certificado. Tampoco demuestran que el upstream OJS esté disponible. No se ha ejecutado `docker compose up`; HTTPS/443 y la redirección HTTP→HTTPS permanecen pendientes. No se modificaron DNS, OPNsense ni reglas de firewall/NAT.


## Inicio del proxy y validación de acceso HTTP público (1-dic-2026)

Tras recibir autorización expresa del administrador, se inició exclusivamente el servicio `proxy` en el host `produccion`. No se iniciaron OJS, MariaDB ni Certbot y no se modificaron DNS, NAT ni reglas de firewall.

### Validación local en producción

El administrador reportó los siguientes resultados:

- `docker compose config --quiet`: validación previa correcta.
- `docker compose up -d --no-deps --pull never proxy`: contenedor `encit-production-platform-proxy-1` iniciado correctamente.
- Estado del servicio: `Up`, con imagen `nginx:1.30.4@sha256:d5792f71a9496b833bc08ea834a758c46e2b6a6306c10f4be926f38a656cdc1c`.
- Publicación Docker: `0.0.0.0:80->80/tcp` y `[::]:80->80/tcp`.
- El host muestra listeners `docker-proxy` en IPv4 y IPv6 para TCP/80.
- `docker port` confirma `0.0.0.0:80` y `[::]:80`.
- La petición HTTP local con Host `xitle.encit.unam.mx` devuelve `503`, respuesta prevista por el vhost preparatorio mientras OJS no esté desplegado.
- Los logs indican que Nginx completó su inicialización y atendió la petición local con estado 503.

### Validación desde una estación externa

Desde una estación externa con dirección de origen `10.17.82.52`, el administrador reportó:

- `Resolve-DnsName xitle.encit.unam.mx -Type A -Server 8.8.8.8`: respuesta A `132.247.168.166`, TTL 7200.
- `Test-NetConnection xitle.encit.unam.mx -Port 80`: `TcpTestSucceeded: True`, destino `132.247.168.166:80`.
- `curl.exe -sS -D - -o NUL http://xitle.encit.unam.mx/`: respuesta `HTTP/1.1 503 Service Temporarily Unavailable`, servidor `nginx`, encabezado `Cache-Control: no-store`.

**Conclusión:** queda validado el recorrido entrante de HTTP/TCP 80 desde la estación externa hasta el proxy Nginx de producción, incluyendo resolución DNS pública, conectividad TCP y respuesta HTTP del vhost. El 503 es intencional y confirma que el proxy atiende la solicitud; no representa una validación de la aplicación OJS.

**Alcance:** el proxy permanece iniciado y TCP/80 publicado. Esta prueba no valida HTTPS/443, emisión ni renovación de Certbot, el challenge ACME, ni el upstream OJS. No se desplegaron OJS/MariaDB/Certbot ni se modificaron DNS, OPNsense, NAT o reglas de firewall. La publicación declarada de IPv6 en Docker (`[::]:80`) no constituye por sí sola una prueba de conectividad IPv6 pública.


## Preparación HTTP-01 webroot y preflight público (1-dic-2026)

El proxy Nginx continuó activo durante toda la preparación. El directorio webroot del host está montado en el contenedor como sólo lectura; Certbot lo montará con escritura para crear los tokens. El directorio de estado Let's Encrypt conserva permisos `0700`.

Se descargó `certbot/certbot:latest` y se registró su identidad para uso reproducible: ID `sha256:c5698da859429ccee0fcc299a8000368198222d1f9e789ab6e388b491e8ce06d`, RepoDigest `certbot/certbot@sha256:c5698da859429ccee0fcc299a8000368198222d1f9e789ab6e388b491e8ce06d`, plataforma `linux/amd64`. Las ejecuciones futuras quedan fijadas por ese digest.

El preflight externo del challenge se completó con HTTP 200 y cuerpo exacto. No se detuvo ni recreó el proxy; no se ejecutó Certbot `certonly` ni `renew`; no se emitió certificado ni se configuró HTTPS/443 o renovación automática.

**Estado:** preparado el procedimiento HTTP-01 webroot y validada públicamente la ruta del challenge. La emisión real permanece pendiente de autorización y ejecución explícitas.


## Emisión real del certificado Let's Encrypt (1-dic-2026)

El administrador ejecutó Certbot en contenedor, fijado por digest, mediante **HTTP-01 webroot** para `xitle.encit.unam.mx`. La operación terminó con código de salida `0` y Certbot informó `Successfully received certificate`.

Validaciones reportadas en producción:

- Certbot guardó el certificado en `/etc/letsencrypt/live/xitle.encit.unam.mx/fullchain.pem` y la llave privada en `/etc/letsencrypt/live/xitle.encit.unam.mx/privkey.pem`.
- Las pruebas `test -s` confirmaron que ambos archivos existen y no están vacíos.
- Sujeto: `CN=xitle.encit.unam.mx`.
- Emisor: Let's Encrypt, `YE2`.
- SAN: `DNS:xitle.encit.unam.mx`.
- Vigencia X.509 reportada en UTC: desde `2026-12-01 18:39:14 GMT` hasta `2027-03-01 18:39:13 GMT`.
- El proxy `encit-production-platform-proxy-1` permaneció `Up` y publicando únicamente TCP/80 durante la emisión y al finalizar.

**Conclusión:** la validación ACME de Let's Encrypt y la emisión real del certificado público quedaron completadas mediante webroot, sin detener Nginx. La llave privada permanece en el almacenamiento protegido de Certbot y no se incorpora al repositorio.

**Alcance y pendientes:** esta emisión no habilita por sí misma HTTPS/443. El proxy continúa con la configuración HTTP preparatoria; todavía falta montar el estado/certificado en Nginx, preparar y validar el vhost TLS, publicar TCP/443 y comprobar HTTPS desde una estación externa. No se ha ejecutado `renew --dry-run` ni se ha configurado renovación automática. OJS y MariaDB de producción no se iniciaron en esta etapa.


## Preparación de HTTPS en Nginx (1-dic-2026)

Tras la emisión real del certificado, se preparó en la rama PR la configuración para habilitar TLS en el proxy de producción. Estos cambios documentales/configurativos todavía requieren materialización y validación en el host antes de considerarse desplegados.

Cambios preparados:

- `repos/infrastructure/production/docker-compose.yml`: publica TCP/443 además de TCP/80 y monta `./letsencrypt` en `/etc/letsencrypt` como sólo lectura. El estado privado de Certbot no se copia al repositorio.
- `repos/infrastructure/production/proxy/conf.d/xitle.encit.unam.mx.conf`: conserva HTTP-01 en `/.well-known/acme-challenge/`, redirige el resto de HTTP a HTTPS y configura TLS 1.2/1.3 para `xitle.encit.unam.mx`. El vhost HTTPS devuelve temporalmente HTTP 503 mientras OJS no esté desplegado.
- El vhost TLS configura HSTS sólo para el hostname, sin `includeSubDomains`.
- Se mantiene la imagen Nginx fijada por digest y los montajes de configuración como sólo lectura.

### Aplicación controlada en producción

Antes de recrear el proxy, comprobar que los archivos del certificado existen en el host, que el directorio de estado está montado y que Nginx puede leer la cadena y la llave. Validar primero Compose y la sintaxis de Nginx con los montajes reales. Sólo entonces recrear el servicio proxy; no iniciar OJS ni MariaDB como parte de este cambio.

Después del despliegue, comprobar:
- Contenedor proxy `Up`, publicación TCP/80 y TCP/443.
- `nginx -t` exitoso.
- HTTP redirige a HTTPS, excepto el endpoint HTTP-01 que continúa sirviendo tokens.
- HTTPS presenta el certificado correcto, con SAN `xitle.encit.unam.mx` y cadena de confianza válida desde una estación externa.
- El vhost HTTPS devuelve 503 hasta que la aplicación OJS sea desplegada; este estado es intencional.

**Estado al preparar esta sección:** los cambios de Compose y vhost se encuentran en la rama documental PR, pero aún no se ha reportado su aplicación en el host. No se debe afirmar que TCP/443 o HTTPS están activos hasta completar las pruebas locales y externas. No se ha probado renovación `renew --dry-run` ni configurado renovación automática.
