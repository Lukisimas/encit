# Jenkins institucional

Un único Jenkins atiende todos los repositorios.

## Convención de ramas

- `feature/*`: build y pruebas, sin despliegue persistente.
- `develop`: despliegue DEV.
- `release/*`: build candidato + TEST; si pasa, crear tag `tested-<sha>`.
- `main`: despliegue de la imagen ya probada, sin reconstrucción.

## Hosts y credenciales

| Credencial Jenkins | Destino | Uso |
|---|---|---|
| `control-deploy-ssh` | `deploy@10.129.100.2` | DEV y TEST |
| `production-deploy-ssh` | `deploy@10.129.101.2` | Producción |
| `gitea-registry` | Registry institucional | Publicación/descarga de imágenes |

Las claves privadas se almacenan únicamente en Jenkins Credentials. La clave pública
correspondiente debe estar autorizada en `~deploy/.ssh/authorized_keys` del host destino.

## Cuenta operativa deploy

La cuenta `deploy` debe aprovisionarse de forma explícita en ambos servidores antes de
configurar los jobs:

1. Crear el grupo y la cuenta si aún no existen (en cada host):

   ```bash
   getent group deploy >/dev/null || sudo groupadd deploy
   id deploy >/dev/null 2>&1 || sudo useradd --create-home --gid deploy --shell /bin/bash deploy
   sudo usermod -aG docker deploy
   ```

2. Instalar su clave pública SSH en `~deploy/.ssh/authorized_keys`, con propietario
   `deploy:deploy`, directorio `0700` y archivo `0600`.
3. En el host de producción, agregar `deploy` al grupo `docker` y comprobar la nueva
   sesión SSH. En el host de control, aplicar el mismo criterio si los pipelines ejecutan
   Docker Compose remotamente.
4. Confirmar que `deploy` puede ejecutar `docker info` y `docker compose version`
   sin sudo.

**Advertencia:** pertenecer al grupo `docker` concede privilegios equivalentes a root.
Debe limitarse a la cuenta técnica de despliegue y protegerse su clave SSH como credencial
privilegiada. No conceder acceso interactivo a personas ni reutilizar esa clave.

El bootstrap de producción no crea la cuenta ni instala claves. Falla de forma segura si
`deploy`, su grupo primario o el grupo `docker` no existen, o si no tiene membresía
efectiva en `docker`. También prepara `/data/encit/backups/<app>/prod` como
`deploy:deploy`, modo `0700`.

## Seguridad y operación

- `gitea-registry`: usuario/token para Registry.
- Credenciales específicas de secretos sólo cuando el pipeline realmente las requiera.
- No montar `/var/run/docker.sock` del host en Jenkins. El paquete usa Docker-in-Docker separado.
- Los despliegues de producción deben respaldar antes de actualizar y utilizar exclusivamente
  la imagen marcada como probada en TEST.
- No guardar archivos `.env`, claves privadas ni tokens en Git.

## Validaciones automatizadas

El workflow `Validate infrastructure package` se ejecuta en cada Pull Request y push a
`main` o `docs/**`. Ejecuta la validación del paquete, comprueba sintaxis Bash y valida
la configuración de Compose para los entornos declarados mediante sus archivos
`.env.example`. Un resultado verde confirma validaciones estáticas; no acredita conectividad
SSH, membresía real de `deploy`, acceso a Docker en los hosts ni disponibilidad de servicios.

## Estado de aprovisionamiento y validación SSH para TEST (3-dic-2026)

El aprovisionamiento local de la cuenta técnica en el host `pruebas`
(`10.129.100.2`) fue realizado y verificado mediante comandos ejecutados
por el administrador:

- Cuenta `deploy`: UID 988, grupo primario `deploy` (GID 988) y grupo
  suplementario `docker` (GID 989).
- Contraseña de `deploy`: bloqueada; no recibió sudo general.
- `/home/deploy` y `/home/deploy/.ssh`: propietario `deploy:deploy`,
  permisos `0700`.
- Clave pública Ed25519 dedicada a TEST instalada en
  `/home/deploy/.ssh/authorized_keys`, propietario `deploy:deploy`,
  permisos `0600`. Huella de la clave cliente:
  `SHA256:1xKT7Kv3z0PNWcI6XPaZeioeb1FaQKg1veMa2hnYVow`.
- Clave de host Ed25519 reportada directamente desde `pruebas`:
  `SHA256:yuI+JTnSFm2M1iEYVvrZU9Hk6cNBTvFhA8GK5Amzn00`.

La pertenencia de `deploy` al grupo `docker` implica privilegios equivalentes
a root y debe tratarse como acceso privilegiado. La cuenta no recibió sudo general.
La clave de host Ed25519 de `10.129.100.2` se obtuvo con `ssh-keyscan` y su
huella se comparó con la verificada directamente en el host; ambas coincidieron.
La entrada se instaló en el `known_hosts` persistente de Jenkins
(`/var/jenkins_home/.ssh/known_hosts`, respaldado por
`/srv/encit/data/jenkins/home/.ssh/known_hosts`), con directorio modo `0700`
y archivo modo `0600`. Desde el contenedor, ejecutando como UID/GID 1000
(`jenkins`), se confirmó que el archivo es legible.

La credencial Jenkins `control-deploy-ssh` fue creada como credencial SSH
y asignada al usuario `deploy`. La validación se ejecutó en el job temporal
`prueba-ssh-deploy-test`, mediante el plugin SSH Agent y con comprobación estricta
de la clave de host (`StrictHostKeyChecking=yes`). La huella presentada por
`ssh-add -L`, calculada con `ssh-keygen -lf -`, coincidió con la clave pública
instalada en `authorized_keys`:
`SHA256:1xKT7Kv3z0PNWcI6XPaZeioeb1FaQKg1veMa2hnYVow`.

La ejecución del Pipeline terminó en `SUCCESS` y confirmó:

- Autenticación SSH no interactiva a `deploy@10.129.100.2`.
- Identidad remota: UID 988 (`deploy`), GID primario 988 y grupo suplementario
  989 (`docker`).
- Acceso al Docker Engine del host `pruebas`: versión `29.7.2`, host
  `pruebas`.
- Docker Compose remoto: versión `v5.5.0`.

La consulta `docker info` respondió desde el motor del host; el Docker-in-Docker
permanece separado y se utiliza para build/test/publicación. Queda validada la ruta
Jenkins → SSH → cuenta `deploy` → Docker Engine del host TEST. La prueba sólo
ejecutó consultas de lectura; no ejecutó operaciones Compose ni modificó contenedores,
volúmenes, imágenes o servicios OJS/MariaDB.

El estado de `deploy` y de `production-deploy-ssh` en producción no se verificó.
No se ha realizado despliegue en TEST ni PROD. La conectividad validada no constituye
autorización para ejecutar `docker compose pull`, `docker compose up` ni otras
operaciones de despliegue.

## Preparación del job de despliegue de Revista Xitle en TEST (3-dic-2026)

El despliegue se prepara como un job independiente, `despliegue-revista-test`,
que consume un build ya publicado por `revista-xitle`; no reconstruye la aplicación.
El artefacto `release-manifest.json` archivado por el job de construcción es la fuente
para validar el repositorio, rama, commit, versión OJS y referencia de imagen por digest
antes de permitir cualquier operación remota.

En Jenkins se instaló el plugin **Copy Artifact** (versión reportada
`805.v9d1393350780`). El job de despliegue lo utilizará para copiar
`release-manifest.json` desde el build de origen seleccionado de `revista-xitle`.
La instalación fue reportada por el administrador; aún no se ha validado su uso en
el Pipeline del job de despliegue.

### Archivos de despliegue TEST

La documentación de la aplicación y la inspección reportada por el administrador
confirman las siguientes rutas en el host `pruebas`:

- Directorio de despliegue: `/srv/encit/apps/revista/dev/deploy/testing`.
- Compose: `/srv/encit/apps/revista/dev/deploy/testing/compose.yaml`.
- Archivo de variables real: `/srv/encit/apps/revista/dev/deploy/testing/.env`.
- Plantilla versionada: `deploy/testing/.env.example` en el repositorio de la aplicación.

El archivo `.env` real contiene credenciales y no debe leerse, imprimirse,
copiarse a artefactos ni incorporarse a Git. El job debe usarlo localmente en el host
remoto mediante Docker Compose, sin revelar sus valores en el log de Jenkins.

Las rutas persistentes son independientes del checkout de la aplicación:

- MariaDB: `/srv/encit/data/revista/test/mariadb`.
- Configuración: `/srv/encit/data/revista/test/config`.
- Archivos privados: `/srv/encit/data/revista/test/files`.
- Archivos públicos: `/srv/encit/data/revista/test/public`.
- Caché: `/srv/encit/data/revista/test/cache`.

El Compose utiliza las redes externas `ojs_internal` y `encit_control_edge`,
y no publica puertos directamente. La configuración de OJS ya fue instalada
(`installed=On`); el job de actualización no debe ejecutar el generador inicial,
modificar `config.inc.php`, recrear MariaDB ni alterar los volúmenes persistentes.

### Alcance y estado

El diseño del job contempla validar el manifiesto y la imagen por digest, comprobar
estáticamente la configuración Compose y las rutas requeridas, y limitar la actualización
del servicio a `web`. La validación estática debe evitar iniciar o modificar servicios.

A la fecha de esta documentación, el job de despliegue no ha sido validado ni se ha
ejecutado un despliegue. Las operaciones `docker compose pull web` y
`docker compose up -d --no-deps web` son mutables y requieren autorización expresa
e independiente. No se autoriza por esta documentación iniciar, reiniciar o recrear
servicios, ni realizar cambios en producción.

## Inclusión de la versión OJS en el manifiesto de publicación (3-dic-2026)

En el Jenkinsfile del job constructor `revista-xitle` se incorporó el campo
`ojs_version` al objeto raíz de `release-manifest.json`, interpolando
`env.OJS_VERSION`. La definición del pipeline establece
`OJS_VERSION = '3.5.0-6'`; además, la etapa de validación comprueba que el
Dockerfile declare exactamente `ARG OJS_VERSION=3.5.0-6` y la construcción
de la imagen recibe esa variable mediante `--build-arg OJS_VERSION="$OJS_VERSION"`.

La modificación local revisada añade únicamente el campo de versión al manifiesto.
`git diff --check` no reportó errores y la búsqueda de `OJS_VERSION` confirmó
su definición, validación en el Dockerfile, uso como argumento de construcción e
interpolación en el manifiesto.

El cambio se publicó en Gitea `encit/encit-infrastructure`, rama `main`,
commit `c441ebe22c2e3677ea9359a35749c23878fe47f1`. El job constructor
`revista-xitle` se ejecutó nuevamente y terminó en `SUCCESS` (build #7).
El pipeline obtuvo el Jenkinsfile desde ese commit, validó el contrato OJS
`3.5.0-6`, construyó la imagen, ejecutó los smoke tests, publicó la imagen
y archivó `release-manifest.json`.

El manifiesto del build #7 fue inspeccionado y contiene:
- `schema_version: 1`.
- `ojs_version: "3.5.0-6"`.
- Aplicación: repositorio `encit/revista`, rama `main`, commit
  `21ae67c0dbfaf318b012d88f3df514cc1769188c`.
- Imagen: `git.infra.encit.unam.mx/encit/revista`, tag asociado al commit
  de aplicación y digest `sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.
- Número de build: `7`.

Queda validada la incorporación de la versión OJS en el artefacto publicado.
El digest coincide con el del build #6, coherente con que no hubo cambios en
el commit de la aplicación. El pipeline construyó y publicó la imagen, pero no
ejecutó despliegue ni modificó servicios OJS/MariaDB. El job de despliegue
TEST sigue pendiente de validación y ejecución; cualquier operación mutable
de despliegue requiere autorización expresa e independiente.


## Preparación operativa del Pipeline `despliegue-revista-test` (4-dic-2026)

La implementación inicial se define como Pipeline independiente y de sólo lectura.
Debe aceptar el número del build origen mediante el parámetro `SOURCE_BUILD`
(inicialmente `7`) y recuperar únicamente `release-manifest.json` desde
`revista-xitle` mediante Copy Artifact. Antes de cualquier conexión remota debe
validar, sin confiar en el nombre del artefacto por sí solo:

- `schema_version = 1`, `build.number = SOURCE_BUILD` y `ojs_version = 3.5.0-6`.
- Repositorio de aplicación `encit/revista`, rama `main` y commit hexadecimal.
- Repositorio de imagen `git.infra.encit.unam.mx/encit/revista`.
- Tag asociado exactamente al commit, digest con formato SHA-256 y referencia
  `repositorio@digest` consistente con ambos.
- Existencia de la imagen en Registry mediante inspección del manifiesto por digest,
  autenticando con la credencial Jenkins `gitea-registry`; no descargar la imagen.

Después, el Pipeline debe usar `sshagent` con `control-deploy-ssh` y
`StrictHostKeyChecking=yes`, utilizando el `known_hosts` ya verificado. En
`pruebas` debe comprobar como usuario `deploy` que `.env` y `compose.yaml`
son legibles, sin imprimir ni copiar el contenido de `.env`; que existen las
rutas persistentes y redes externas requeridas; y que Docker Compose puede resolver
estáticamente el proyecto con la imagen del manifiesto asignada a `web`.
La comprobación remota termina con `docker compose config --quiet` y consultas
de configuración; no debe ejecutar `pull`, `up`, `down`, `restart`,
migraciones ni el generador de configuración OJS.

**Estado al 4-dic-2026:** el administrador confirmó que el job
`despliegue-revista-test` todavía no existe. El diseño y las credenciales necesarias
están identificados, pero no se ha creado ni ejecutado ese Pipeline. Esta sesión no
dispone de acceso a la interfaz administrativa de Jenkins para crear el ítem; por
ello, no se registra la creación como realizada. La instalación del plugin Copy
Artifact y la prueba SSH independiente sí fueron reportadas previamente. La primera
ejecución del nuevo job deberá validar el uso real de Copy Artifact, el acceso de
Registry y la legibilidad de los archivos remotos antes de considerar el Pipeline
validado. No se ha desplegado ni modificado OJS TEST o PROD.


## Primera ejecución de `despliegue-revista-test` (4-dic-2026)

El administrador creó el job independiente y ejecutó el Pipeline con
`SOURCE_BUILD=7`. La etapa **Obtener manifiesto** completó la copia de un
artefacto desde `revista-xitle`, build #7. La ejecución se detuvo al instanciar
`groovy.json.JsonSlurperClassic`: Jenkins Script Security rechazó la firma
por no estar aprobada (`RejectedAccessException`). Las etapas de verificación
de Registry y validación SSH remota fueron omitidas por el fallo anterior.

El resultado global fue `FAILURE`. No se alcanzaron las etapas que consultan
Registry o el host TEST; no se ejecutó `docker pull`, Compose ni operación de
despliegue, y no se modificaron servicios.

### Corrección propuesta

No desactivar el sandbox ni aprobar indiscriminadamente firmas. Sustituir
`new JsonSlurperClassic()` por el paso Pipeline `readJSON file: ...` del plugin
**Pipeline Utility Steps**, si está instalado; si no, instalar ese plugin y
volver a ejecutar. El paso lee el artefacto JSON sin instanciar directamente
una clase Groovy desde el script. Mantener todas las comprobaciones de esquema,
repositorio, rama, commit, versión, tag, digest y referencia de imagen. Si se
opta por la aprobación de Script Security, aprobar únicamente la firma concreta
mostrada por Jenkins tras revisar su alcance; no deshabilitar el sandbox.

**Estado:** Copy Artifact queda comprobado para el build #7. El análisis del
manifiesto, la consulta de Registry y la conexión SSH desde el nuevo job siguen
pendientes de una ejecución posterior. El job no está validado integralmente y
no se ha realizado despliegue.


## Segunda ejecución de `despliegue-revista-test` (4-dic-2026)

En una nueva ejecución con `SOURCE_BUILD=7`, la etapa **Obtener manifiesto**
completó `copyArtifacts` y el paso `readJSON`. El Pipeline validó el manifiesto:
build 7, OJS `3.5.0-6`, commit de aplicación
`21ae67c0dbfaf318b012d88f3df514cc1769188c` e imagen por digest
`sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.

La etapa **Verificar imagen en Registry** autenticó correctamente y confirmó
que la imagen existe en Registry por digest. La etapa **Validar configuración
remota TEST** inició SSH con la credencial `control-deploy-ssh` y ejecutó
el script remoto, pero éste terminó con código 1. El Pipeline finalizó en
`FAILURE`; las acciones de despliegue no se ejecutaron.

El diagnóstico posterior, ejecutado en `pruebas` como usuario `deploy`,
confirmó que éste no puede leer ninguno de los archivos requeridos:

- `/srv/encit/apps/revista/dev/deploy/testing/.env`: `root:root`,
  modo `0600`.
- `/srv/encit/apps/revista/dev/deploy/testing/compose.yaml`: `root:root`,
  modo `0640`.

La salida de `namei -l` mostró permisos de recorrido en los directorios
intermedios; por tanto, el bloqueo observado corresponde a los permisos de
lectura de los archivos, no a la ruta. Como control adicional, `deploy`
pudo consultar el Docker Engine del host (`29.7.2`, `pruebas`) y
Docker Compose (`v5.5.0`).

**Estado:** quedaron validados Copy Artifact, lectura y validación del
manifiesto, autenticación y localización de la imagen en Registry, y el inicio
de la conexión SSH desde el job. La validación remota de Compose sigue
bloqueada por permisos de lectura. No se ha cambiado ningún permiso, no se
ha leído ni mostrado el contenido del archivo `.env`, y no se ejecutaron
`pull`, `up` ni operaciones sobre servicios OJS/MariaDB.

### Resolución pendiente

Evaluar y autorizar explícitamente un mecanismo de lectura para `deploy`
sobre ambos archivos. Una ACL de sólo lectura por usuario puede habilitar la
validación, pero expone a `deploy` los secretos contenidos en `.env`.
Además, la pertenencia al grupo `docker` ya concede a esa cuenta privilegios
equivalentes a root; debe mantenerse la consideración de cuenta privilegiada.
Después de resolver los permisos, repetir primero la validación de sólo lectura.


## Tercera ejecución de `despliegue-revista-test` y diagnóstico de ruta MariaDB (4-dic-2026)

Después de autorizar y aplicar ACL de lectura para `deploy` sobre los archivos
`.env` y `compose.yaml` del directorio `deploy/testing`, se verificó
mediante `getfacl` y `sudo -u deploy test -r` que ambos archivos son legibles.
No se imprimió ni se incorporó el contenido de `.env` a los registros.

En la siguiente ejecución con `SOURCE_BUILD=7` volvieron a completarse:
la recuperación del artefacto del build #7, el análisis y validación del
manifiesto (OJS `3.5.0-6`, commit de aplicación
`21ae67c0dbfaf318b012d88f3df514cc1769188c`), la autenticación en Registry
y la localización de la imagen por digest
`sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.
La conexión SSH como `deploy` también se estableció correctamente.

La primera instrumentación remota no llegó a ejecutarse porque el bloque
`trap` se había colocado en el shell local de Jenkins y éste respondió
`trap: ERR: bad trap`. Se corrigió la ubicación del bloque de diagnóstico
dentro del heredoc enviado por SSH. La siguiente ejecución confirmó que las
comprobaciones iniciales de archivos pasaron y falló en la primera comprobación
de directorios persistentes, correspondiente a
`/srv/encit/data/revista/test/mariadb` (línea 13 del script remoto).

La inspección administrativa de la ruta con `sudo namei -l`, `sudo stat`
y la prueba `sudo -u deploy test -d` confirmó que el directorio MariaDB
**existe**, pero no es accesible mediante recorrido por `deploy`. Los
directorios padre `/srv/encit/data/revista` y
`/srv/encit/data/revista/test` son `root:root`, modo `0750`; el
directorio final `mariadb` es `999:systemd-journal`, modo `0750`.
La cuenta `deploy` no pertenece al grupo `root`, por lo que no tiene
permiso de recorrido en esos directorios padre. No se modificaron propietarios,
modos ni ACL de las rutas persistentes.

**Estado:** la validación remota sigue fallando por falta de permiso de
recorrido de `deploy` en la ruta persistente MariaDB. No se debe concluir
que el directorio falta. La resolución debe evaluar el permiso mínimo de
recorrido sobre los directorios padre, sin conceder listado ni lectura de
su contenido y sin cambiar los permisos del directorio MariaDB. Cualquier
cambio de ACL adicional requiere autorización explícita. No se ejecutaron
`pull`, `up`, reinicios, migraciones ni operaciones sobre los servicios
OJS/MariaDB; no hubo despliegue.

## Resolución de permisos y validación integral de sólo lectura de TEST (4-dic-2026)

Tras el diagnóstico de la tercera ejecución, el administrador autorizó y aplicó
ACL de recorrido (`u:deploy:--x`) en los directorios padre
`/srv/encit/data/revista` y `/srv/encit/data/revista/test`.
La comprobación ejecutada como `deploy` confirmó que ambos directorios
permiten recorrido y que `/srv/encit/data/revista/test/mariadb` es accesible.
No se modificaron el propietario ni los permisos del directorio MariaDB.

La comprobación posterior identificó otro bloqueo: `deploy` no podía recorrer
`/srv/encit/data/revista/test/config`. El administrador aplicó una ACL
de recorrido para `deploy` sobre ese directorio. La siguiente ejecución
del Pipeline pasó las comprobaciones remotas de directorios persistentes y
configuración, incluida la verificación de existencia de
`config.inc.php`; no se necesitó conceder al Pipeline lectura del archivo
de configuración.

La ejecución de `despliegue-revista-test` con `SOURCE_BUILD=7` terminó
en **SUCCESS**. Se completaron las seis etapas:

1. Recuperación de `release-manifest.json` del build #7 y validación de
   esquema, versión OJS `3.5.0-6`, commit de aplicación
   `21ae67c0dbfaf318b012d88f3df514cc1769188c` y referencia de imagen.
2. Autenticación en Registry y localización de la imagen por digest
   `sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.
3. Conexión SSH estricta como `deploy` al host TEST.
4. Comprobación de directorios persistentes y configuración.
5. Verificación de redes Docker y validación estática de Compose.
6. Verificación de servicios, imagen, redes y puertos; el Pipeline informó
   `Compose válido` y `VALIDACIÓN CORRECTA`.

Esta ejecución valida el flujo de comprobación Jenkins → Registry → SSH →
host TEST y la resolución estática del proyecto Compose con la imagen del
manifiesto. **No constituye un despliegue**: no se ejecutaron `docker pull`,
`docker compose pull`, `up`, `down`, reinicios, recreaciones, migraciones
ni cambios en servicios OJS/MariaDB o volúmenes persistentes.

El log mostró la advertencia de Docker de que las credenciales de Registry
quedan almacenadas sin cifrar en `/var/jenkins_home/.docker/config.json`.
La autenticación y la inspección por digest funcionaron; la advertencia queda
registrada como mejora de seguridad pendiente (configurar un credential helper
o un mecanismo equivalente).


## Etapa de despliegue controlado de OJS en TEST (4-dic-2026)

El administrador autorizó el despliegue de OJS `3.5.0-6`, build #7,
exclusivamente en TEST (`pruebas`, `10.129.100.2`). La autorización no incluye
PROD ni cambios en MariaDB, `config.inc.php` o volúmenes persistentes.

La imagen aprobada se fija por digest, no por tag:

- Referencia: `git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.
- Build de origen: `revista-xitle #7`.
- Commit de la aplicación: `21ae67c0dbfaf318b012d88f3df514cc1769188c`.

### Diseño de la etapa Jenkins

El Pipeline de `despliegue-revista-test` debe conservar las seis etapas de
validación ya comprobadas y agregar una etapa final, condicionada por un
parámetro booleano `DEPLOY_TEST` cuyo valor predeterminado sea `false`.
La etapa sólo puede habilitarse después de validar el manifiesto del build
seleccionado y confirmar que `IMAGE_REF` contiene exactamente la referencia
por digest aprobada. El valor de `IMAGE_REF` debe proceder del manifiesto
validado, nunca de una entrada libre del usuario.

Declaración del parámetro en un Pipeline declarativo (si el job todavía no
lo tiene):

```groovy
parameters {
    string(name: 'SOURCE_BUILD', defaultValue: '7',
           description: 'Build de revista-xitle cuyo manifiesto se validará')
    booleanParam(name: 'DEPLOY_TEST', defaultValue: false,
                 description: 'Ejecutar la etapa de despliegue en TEST')
}
```

La siguiente etapa presupone que la etapa de validación previa asignó
`env.IMAGE_REF` a la referencia completa `repositorio@sha256:digest`
extraída del `release-manifest.json` y validó su coherencia con repositorio,
rama, commit, tag, versión y build. El bloque remoto vuelve a validar el
formato y falla de forma cerrada si el servicio `web` no está ejecutándose
exactamente en una instancia o si no puede conservar la imagen anterior.

```groovy
stage('Desplegar web TEST') {
    when {
        expression { params.DEPLOY_TEST == true }
    }
    steps {
        sshagent(credentials: ['control-deploy-ssh']) {
            sh(label: 'Actualizar únicamente OJS web en TEST', script: '''
                set -eu
                : "$IMAGE_REF"
                printf '%s\n' "$IMAGE_REF" |
                    grep -Eq '^git[.]infra[.]encit[.]unam[.]mx/encit/revista@sha256:[0-9a-f]{64}

                ssh -o BatchMode=yes \
                    -o StrictHostKeyChecking=yes \
                    -o UserKnownHostsFile=/var/jenkins_home/.ssh/known_hosts \
                    deploy@10.129.100.2 "bash -s -- '$IMAGE_REF'" <<'REMOTE'
set -Eeuo pipefail
IMAGE_REF="$1"
[[ "$IMAGE_REF" =~ ^git[.]infra[.]encit[.]unam[.]mx/encit/revista@sha256:[0-9a-f]{64}$ ]]

cd /srv/encit/apps/revista/dev/deploy/testing
test -r .env
test -r compose.yaml
test -f /srv/encit/data/revista/test/config/config.inc.php

compose() {
    local image="$1"
    shift
    IMAGE="$image" docker compose --env-file .env -f compose.yaml "$@"
}

# Revalidar configuración sin imprimir variables ni secretos.
compose "$IMAGE_REF" config --quiet

# Exigir una instancia web activa y conservar su referencia local.
mapfile -t OLD_CIDS < <(compose "$IMAGE_REF" ps -q web)
test "${#OLD_CIDS[@]}" -eq 1
PREVIOUS_IMAGE="$(docker inspect --format '{{.Config.Image}}' "${OLD_CIDS[0]}")"
test -n "$PREVIOUS_IMAGE"
docker image inspect "$PREVIOUS_IMAGE" >/dev/null
printf 'Imagen anterior: %s\n' "$PREVIOUS_IMAGE"

# Descargar únicamente la imagen web fijada por digest.
compose "$IMAGE_REF" pull web
docker image inspect "$IMAGE_REF" >/dev/null
docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' \
    "$IMAGE_REF" | grep -Fx "$IMAGE_REF" >/dev/null

verify_web() {
    local expected="$1" cid state health code
    mapfile -t CIDS < <(compose "$expected" ps -q web)
    test "${#CIDS[@]}" -eq 1 || return 1
    cid="${CIDS[0]}"
    state="$(docker inspect --format '{{.State.Status}}' "$cid")"
    test "$state" = running || return 1
    health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$cid")"
    test "$health" = none || test "$health" = healthy || return 1
    code="$(docker exec "$cid" php -r '
        $ctx = stream_context_create(["http" => [
            "timeout" => 10, "ignore_errors" => true,
            "follow_location" => 0
        ]]);
        $h = @get_headers("http://127.0.0.1/", 0, $ctx);
        if (!is_array($h) ||
            !preg_match("`^HTTP/\\S+\\s+([0-9]{3})`", $h[0], $m)) {
            exit(1);
        }
        echo $m[1];
        exit(((int)$m[1] >= 200 && (int)$m[1] < 400) ? 0 : 1);
    ')" || return 1
    case "$code" in 2??|3??) ;; *) return 1 ;; esac
    printf 'web activo; HTTP %s; health=%s\n' "$code" "$health"
}

# Recrear exclusivamente web; no tocar dependencias ni volúmenes.
if ! compose "$IMAGE_REF" up -d --no-deps --pull never web ||
   ! verify_web "$IMAGE_REF"; then
    echo 'Fallo de despliegue/verificación; intentando restaurar web anterior.' >&2
    if compose "$PREVIOUS_IMAGE" up -d --no-deps --pull never web &&
       verify_web "$PREVIOUS_IMAGE"; then
        echo 'Rollback de web completado.' >&2
    else
        echo 'ERROR: rollback automático no confirmado; requiere intervención.' >&2
    fi
    exit 1
fi

echo 'DESPLIEGUE TEST CORRECTO: sólo web actualizado.'
REMOTE
            ''')
        }
    }
}
```

### Comportamiento y límites

1. `DEPLOY_TEST=false` mantiene el job en modo de validación; sólo al
   seleccionar expresamente `true` se ejecuta la etapa mutante.
2. SSH conserva la comprobación estricta de host y usa exclusivamente
   `control-deploy-ssh` hacia `deploy@10.129.100.2`.
3. Compose recibe `IMAGE_REF` como variable de entorno, con precedencia
   sobre `IMAGE` del archivo `.env`. El archivo real no se imprime ni se
   copia a artefactos.
4. Antes de actualizar se exige exactamente un contenedor `web` y que su
   imagen anterior siga disponible localmente. Si no se cumple, no se
   continúa.
5. `compose pull web` descarga sólo la imagen fijada por digest. Después,
   `compose up -d --no-deps --pull never web` actualiza únicamente `web`.
   No se ejecutan `down`, `restart`, `--remove-orphans`, migraciones ni
   comandos sobre MariaDB.
6. La comprobación exige contenedor en estado `running`, healthcheck
   `healthy` cuando la imagen lo defina y respuesta HTTP local 2xx/3xx
   desde Apache/PHP. Si falla la actualización o la comprobación, intenta
   restaurar la referencia anterior de `web` sin descargar otra imagen.
   El rollback se informa como completado sólo si vuelve a pasar la misma
   comprobación.
7. La imagen anterior no se elimina. No se limpian imágenes, redes, volúmenes,
   respaldos ni archivos.

### Estado de implementación

La etapa queda preparada en esta documentación, pero **no está instalada en
Jenkins ni se ha ejecutado**. La interfaz y la configuración del job no están
disponibles para esta sesión. El despliegue autorizado tampoco se considera
realizado hasta que Jenkins ejecute la etapa y se comprueben sus registros.

Antes de habilitarla en Jenkins se debe revisar que `IMAGE_REF` se asigne
desde el manifiesto validado y que el job use `DEPLOY_TEST` con valor
predeterminado `false`. La primera ejecución debe usar `SOURCE_BUILD=7` y
`DEPLOY_TEST=true`. El resultado y cualquier incidencia deberán añadirse a
esta PR después de revisar el log y el estado real del host.


                ssh -o BatchMode=yes \
                    -o StrictHostKeyChecking=yes \
                    -o UserKnownHostsFile=/var/jenkins_home/.ssh/known_hosts \
                    deploy@10.129.100.2 "bash -s -- '$IMAGE_REF'" <<'REMOTE'
set -Eeuo pipefail
IMAGE_REF="$1"
[[ "$IMAGE_REF" =` ^git\.infra\.encit\.unam\.mx/encit/revista@sha256:[0-9a-f]{64}$ ]]

cd /srv/encit/apps/revista/dev/deploy/testing
test -r .env
test -r compose.yaml
test -f /srv/encit/data/revista/test/config/config.inc.php

compose() {
    local image="$1"
    shift
    IMAGE="$image" docker compose --env-file .env -f compose.yaml "$@"
}

# Revalidar configuración sin imprimir variables ni secretos.
compose "$IMAGE_REF" config --quiet

# Exigir una instancia web activa y conservar su referencia local.
mapfile -t OLD_CIDS < <(compose "$IMAGE_REF" ps -q web)
test "${#OLD_CIDS[@]}" -eq 1
PREVIOUS_IMAGE="$(docker inspect --format '{{.Config.Image}}' "${OLD_CIDS[0]}")"
test -n "$PREVIOUS_IMAGE"
docker image inspect "$PREVIOUS_IMAGE" >/dev/null
printf 'Imagen anterior: %s\n' "$PREVIOUS_IMAGE"

# Descargar únicamente la imagen web fijada por digest.
compose "$IMAGE_REF" pull web
docker image inspect "$IMAGE_REF" >/dev/null
docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' \
    "$IMAGE_REF" | grep -Fx "$IMAGE_REF" >/dev/null

verify_web() {
    local expected="$1" cid state health code
    mapfile -t CIDS < <(compose "$expected" ps -q web)
    test "${#CIDS[@]}" -eq 1 || return 1
    cid="${CIDS[0]}"
    state="$(docker inspect --format '{{.State.Status}}' "$cid")"
    test "$state" = running || return 1
    health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$cid")"
    test "$health" = none || test "$health" = healthy || return 1
    code="$(docker exec "$cid" php -r '
        $ctx = stream_context_create(["http" => [
            "timeout" => 10, "ignore_errors" => true,
            "follow_location" => 0
        ]]);
        $h = @get_headers("http://127.0.0.1/", 0, $ctx);
        if (!is_array($h) ||
            !preg_match("`^HTTP/\\S+\\s+([0-9]{3})`", $h[0], $m)) {
            exit(1);
        }
        echo $m[1];
        exit(((int)$m[1] >= 200 && (int)$m[1] < 400) ? 0 : 1);
    ')" || return 1
    case "$code" in 2??|3??) ;; *) return 1 ;; esac
    printf 'web activo; HTTP %s; health=%s\n' "$code" "$health"
}

# Recrear exclusivamente web; no tocar dependencias ni volúmenes.
if ! compose "$IMAGE_REF" up -d --no-deps --pull never web ||
   ! verify_web "$IMAGE_REF"; then
    echo 'Fallo de despliegue/verificación; intentando restaurar web anterior.' >&2
    if compose "$PREVIOUS_IMAGE" up -d --no-deps --pull never web &&
       verify_web "$PREVIOUS_IMAGE"; then
        echo 'Rollback de web completado.' >&2
    else
        echo 'ERROR: rollback automático no confirmado; requiere intervención.' >&2
    fi
    exit 1
fi

echo 'DESPLIEGUE TEST CORRECTO: sólo web actualizado.'
REMOTE
            ''')
        }
    }
}
```

### Comportamiento y límites

1. `DEPLOY_TEST=false` mantiene el job en modo de validación; sólo al
   seleccionar expresamente `true` se ejecuta la etapa mutante.
2. SSH conserva la comprobación estricta de host y usa exclusivamente
   `control-deploy-ssh` hacia `deploy@10.129.100.2`.
3. Compose recibe `IMAGE_REF` como variable de entorno, con precedencia
   sobre `IMAGE` del archivo `.env`. El archivo real no se imprime ni se
   copia a artefactos.
4. Antes de actualizar se exige exactamente un contenedor `web` y que su
   imagen anterior siga disponible localmente. Si no se cumple, no se
   continúa.
5. `compose pull web` descarga sólo la imagen fijada por digest. Después,
   `compose up -d --no-deps --pull never web` actualiza únicamente `web`.
   No se ejecutan `down`, `restart`, `--remove-orphans`, migraciones ni
   comandos sobre MariaDB.
6. La comprobación exige contenedor en estado `running`, healthcheck
   `healthy` cuando la imagen lo defina y respuesta HTTP local 2xx/3xx
   desde Apache/PHP. Si falla la actualización o la comprobación, intenta
   restaurar la referencia anterior de `web` sin descargar otra imagen.
   El rollback se informa como completado sólo si vuelve a pasar la misma
   comprobación.
7. La imagen anterior no se elimina. No se limpian imágenes, redes, volúmenes,
   respaldos ni archivos.

### Estado de implementación

La etapa queda preparada en esta documentación, pero **no está instalada en
Jenkins ni se ha ejecutado**. La interfaz y la configuración del job no están
disponibles para esta sesión. El despliegue autorizado tampoco se considera
realizado hasta que Jenkins ejecute la etapa y se comprueben sus registros.

Antes de habilitarla en Jenkins se debe revisar que `IMAGE_REF` se asigne
desde el manifiesto validado y que el job use `DEPLOY_TEST` con valor
predeterminado `false`. La primera ejecución debe usar `SOURCE_BUILD=7` y
`DEPLOY_TEST=true`. El resultado y cualquier incidencia deberán añadirse a
esta PR después de revisar el log y el estado real del host.


## Corrección de escapes Groovy y validación de referencia de imagen (4-dic-2026)

Al probar en Jenkins la etapa documentada de despliegue, el compilador del
Pipeline reportó `WorkflowScript: unexpected char: '\\'` en la expresión
regular de `grep -Eq`. La cadena estaba escrita dentro de un literal Groovy
multilínea (`sh(script: '''...''')`): la barra invertida usada para escapar
el punto en la expresión regular también debía escaparse para Groovy. Para
evitar esta doble interpretación, se sustituyeron los puntos escapados por
la clase regex `[.]`, que representa un punto literal sin usar barras
invertidas.

Se aplicó el mismo criterio a la validación remota de `IMAGE_REF`. Además,
se corrigió la condición Bash que tenía un operador y un carácter de acento
grave mal formados: ahora utiliza el operador regex `=~` y la expresión
`^git[.]infra[.]encit[.]unam[.]mx/encit/revista@sha256:[0-9a-f]{64}$`.

Las dos validaciones quedan conceptualmente así:

```groovy
grep -Eq '^git[.]infra[.]encit[.]unam[.]mx/encit/revista@sha256:[0-9a-f]{64}$'
```

```bash
[[ "$IMAGE_REF" =~ ^git[.]infra[.]encit[.]unam[.]mx/encit/revista@sha256:[0-9a-f]{64}$ ]]
```

La corrección se realizó en la documentación de la rama PR. No se modificó
el Pipeline configurado en Jenkins ni se ejecutó el despliegue. Sigue pendiente
copiar la versión corregida al job, validar que Jenkins compile el Pipeline
y ejecutar primero en modo de validación; la etapa mutante sólo debe ejecutarse
con `DEPLOY_TEST=true` y `SOURCE_BUILD=7`, conforme a la autorización
específica ya concedida para TEST. No se realizaron cambios en PROD.


## Ejecución de la etapa de despliegue: fallo durante la inspección previa (4-dic-2026)

El administrador ejecutó nuevamente `despliegue-revista-test` con el build
origen #7. Las etapas **Obtener manifiesto**, **Verificar imagen en Registry**
y **Validar configuración remota TEST** terminaron correctamente. El
manifiesto identificó OJS `3.5.0-6`, commit de aplicación
`21ae67c0dbfaf318b012d88f3df514cc1769188c` y la imagen fijada por digest
`sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.
La validación remota confirmó nuevamente la configuración Compose y las
rutas de TEST.

La etapa **Desplegar web TEST** sí llegó a ejecutarse, por lo que queda
confirmado que Jenkins compiló el Pipeline y superó la etapa previa de
validación de referencia de imagen. El script remoto comenzó y alcanzó la
captura e inspección de la imagen configurada en el contenedor web existente.
Después, el proceso terminó con:

```text
grep: Invalid collation character
```

El job terminó en `FAILURE`. Según el orden de comandos visible en el log,
el error ocurrió antes de las instrucciones `docker compose pull web` y
`docker compose up -d --no-deps --pull never web`. Por tanto, **no se
descargó la imagen nueva ni se actualizó/recreó el servicio web**. No se
modificaron MariaDB, `config.inc.php`, volúmenes persistentes ni PROD.

### Diagnóstico pendiente

El mensaje de GNU grep es compatible con una expresión de intervalo o clase
de caracteres interpretada bajo una configuración regional problemática.
Sin embargo, el fragmento de log disponible no identifica qué invocación
remota de `grep` lo emitió. La primera validación de referencia
(`grep -Eq` con puntos expresados como `[.]`) aparece superada; por ello,
no se atribuye todavía el error a esa expresión.

Antes de corregir, se debe revisar el bloque completo de la etapa
`Desplegar web TEST` que está actualmente guardado en Jenkins, en especial
todas las invocaciones de `grep` posteriores a la impresión de la imagen
anterior. Para regex POSIX/ERE que usen rangos, una medida portable es
establecer `LC_ALL=C` para esa invocación y verificar la expresión en el
mismo shell/host. No sustituir a ciegas `grep -F` ni cambiar expresiones
que no utilicen rangos. También debe revisarse la línea que imprime
`Imagen anterior`, pues el log muestra el formato `printf Imagen anterior: %s`
sin que aparezca el valor asociado.

**Estado:** validación de manifiesto, Registry y configuración remota TEST
correcta; etapa mutante iniciada pero detenida durante sus comprobaciones
previas. No hay evidencia de que se haya ejecutado `pull` o `up`, ni de
que OJS web se haya desplegado. El diagnóstico exacto y la corrección del
script quedan pendientes de revisar el bloque Jenkins actualmente configurado.


## Diagnóstico exacto del error de grep en el Pipeline de despliegue TEST (4-dic-2026)

El administrador compartió el bloque completo de `stage('Desplegar web TEST')`.
La causa del error anterior `grep: Invalid collation character` quedó
identificada en la primera validación local de `IMAGE_REF`: la expresión
regular abría una comilla simple, pero no la cerraba después de `{64}`.
El shell absorbía líneas posteriores como parte del patrón y grep recibía
una expresión distinta de la pretendida. No era evidencia de un digest
incorrecto ni de un problema intrínseco de locale.

La línea correcta es:

```bash
printf '%s\\n' "$IMAGE_REF" |
    LC_ALL=C grep -Eq '^git[.]infra[.]encit[.]unam[.]mx/encit/revista@sha256:[0-9a-f]{64}$'
```

La corrección cierra la comilla simple, añade el ancla final `$` y fija
`LC_ALL=C` para hacer determinista la interpretación de rangos. La
expresión de puntos `[.]` evita escapes de barra invertida en la cadena
Groovy. El bloque remoto usa además una validación Bash independiente con
`[[ ... =~ ... ]]`.

El código compartido también confirma que el `printf 'Imagen anterior:
%s\\n'` está correctamente formado; la salida truncada observada en el
log fue consistente con la comilla abierta en la instrucción anterior.

**Estado:** diagnóstico del script confirmado por inspección del bloque
completo. La línea corregida se propone para Jenkins, pero todavía no se ha
reportado una nueva compilación ni ejecución posterior a esta corrección.
El último intento terminó antes de `docker compose pull web` y
`docker compose up`; no se considera desplegada la imagen del build #7.
No modificar MariaDB, `config.inc.php`, volúmenes persistentes ni PROD.


## Ejecución del despliegue TEST: verificación fallida después de pull/up (4-dic-2026)

En la ejecución compartida por el administrador, las etapas de obtención del
manifiesto, verificación del Registry y validación remota de TEST terminaron
correctamente. El Pipeline validó el digest del build #7
(`sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`)
y superó la validación corregida de `IMAGE_REF`.

A diferencia del intento anterior, esta vez la etapa mutante sí avanzó:
`docker compose pull web` informó `Pulled` y
`docker compose up -d --no-deps --pull never web` informó que
`encit-revista-test-web-1` estaba `Running`. A continuación falló
`verify_web`. El script intentó ejecutar el mismo procedimiento de
restauración, pero la segunda verificación también falló y Jenkins reportó
`ERROR: rollback automático no confirmado; requiere intervención.`

La imagen registrada antes de actualizar (`PREVIOUS_IMAGE`) era exactamente
la misma referencia por digest que `IMAGE_REF`. Por ello, el intento de
rollback no seleccionó una versión distinta y no constituye evidencia de
restauración a una imagen anterior diferente. El log no identifica cuál
comprobación de `verify_web` falló: puede ser la cardinalidad del servicio,
el estado/health o la solicitud HTTP local; no se debe atribuir la causa sin
inspección de sólo lectura del contenedor.

**Estado:** despliegue ejecutado hasta `pull` y `up`, pero no validado como
correcto. El contenedor fue reportado `Running`; salud funcional y respuesta
HTTP quedan pendientes de comprobación directa en TEST. No repetir el job ni
reiniciar/recrear el contenedor antes de obtener diagnóstico. No hay evidencia
en el log de cambios a MariaDB, `config.inc.php`, volúmenes persistentes o
PROD. El mensaje del `post` de Jenkins `No se realizó despliegue` no
describe correctamente esta ejecución, porque la etapa mutante sí se ejecutó.



## Diagnóstico de verify_web: hostname no permitido en la prueba local (4-dic-2026)

La inspección de sólo lectura del contenedor `encit-revista-test-web-1`
confirmó estado `running` e imagen configurada e imagen efectiva con el
digest esperado del build #7:
`sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.
El contenedor no declara `HEALTHCHECK` (`health=none`); por tanto, la
ausencia de estado de health no debe interpretarse como fallo.

La primera prueba HTTP del Pipeline consultaba `http://127.0.0.1/` y
recibía `HTTP/1.1 400 Bad Request`. Los logs de Apache/PHP identificaron
la causa: OJS rechaza el host `127.0.0.1` porque no está incluido en
`allowed_hosts` (`Server host "127.0.0.1" not allowed!`). En los mismos
logs hay solicitudes anteriores desde el proxy `172.18.0.3` que reciben
`302` y `200`, incluyendo la interfaz administrativa.

Se repitió la prueba dentro del contenedor enviando
`Host: xitle.test.encit.unam.mx` y consultando la URL local
`http://127.0.0.1/`. Resultado observado: `HTTP/1.1 302 Found`,
respuesta válida de redirección de OJS. Esto confirma que el endpoint
responde cuando la comprobación usa un hostname permitido.

**Diagnóstico:** la falla de `verify_web` corresponde a la prueba HTTP
local que no envía el hostname permitido, no a una caída demostrada de
Apache/OJS. La corrección propuesta es que la prueba incluya
`Host: xitle.test.encit.unam.mx` y que la ausencia de `HEALTHCHECK`
se trate como no configurada, no como error.

**Estado:** diagnóstico y prueba manual confirmados en TEST. Aún no se ha
reportado modificación del Pipeline ni una nueva ejecución de Jenkins con
la corrección. El despliegue previo continúa clasificado como no validado
por Jenkins; no se reinició ni recreó el contenedor durante este diagnóstico.


## Ajustes propuestos para verificación HTTP y rollback de web TEST (4-dic-2026)

Al revisar la siguiente versión compartida de `stage('Desplegar web TEST')`,
se confirma la incorporación de dos ajustes respecto del intento anterior:

- La prueba HTTP local de `verify_web` envía
  `Host: xitle.test.encit.unam.mx` al consultar `http://127.0.0.1/`.
  El cambio corresponde al diagnóstico confirmado: OJS devuelve
  `302 Found` cuando recibe ese hostname permitido y rechazaba
  `127.0.0.1` como host HTTP.
- La imagen previa se captura mediante `docker inspect --format '{{.Image}}'`,
  conservando el ID inmutable de la imagen realmente usada por el contenedor,
  en lugar de conservar sólo `{{.Config.Image}}`, que es una referencia
  nominal. El bloque propuesto usa ese ID en `docker compose up` para
  intentar restaurar exclusivamente el servicio `web`.

La etapa mantiene la descarga por digest de la imagen objetivo y la
actualización limitada a `web` mediante
`docker compose up -d --no-deps --pull never web`. La verificación sigue
exigiendo exactamente un contenedor, estado `running`, health
`healthy` cuando exista (o `none` cuando no haya HEALTHCHECK) y respuesta
HTTP 2xx/3xx.

**Estado al documentar:** los ajustes fueron revisados sobre el bloque
compartido en esta conversación. No hay evidencia todavía de que se hayan
guardado en la configuración del job Jenkins, compilado o ejecutado. Por
tanto, se registran como correcciones propuestas y revisadas, no como
cambios aplicados ni como rollback probado. Antes de una nueva ejecución
debe confirmarse que Jenkins tiene exactamente esta versión. La prueba de
que Compose puede recrear `web` usando el ID de imagen previo y que el
rollback funciona queda pendiente de una ejecución controlada; no se debe
afirmar que ya fue validada. No se realizaron cambios en MariaDB,
`config.inc.php`, volúmenes persistentes ni PROD.


## Error de indentación en la validación JSON remota de TEST (4-dic-2026)

El administrador ejecutó el job `despliegue-revista-test` con
`DEPLOY_TEST=false`. La etapa **Validar configuración remota TEST** avanzó
hasta **[5/6] Verificación de servicios e imagen**, donde el intérprete
Python invocado mediante `python3 -c` terminó con:

```text
File "<string>", line 2
    import json, os, sys
IndentationError: unexpected indent
```

El error se produce porque el código Python multilínea conserva los espacios
de indentación del cuerpo del heredoc remoto. Python recibe espacios antes
de la primera instrucción de nivel superior (`import`) y los rechaza.
No es un error de Compose, de la imagen ni de la conexión SSH.

La corrección propuesta es sustituir el programa Python multilínea por una
única instrucción `python3 -c` en una línea, conservando las mismas
aserciones sobre la imagen de `web`, la presencia de `db`, las redes
externas `ojs_internal` y `encit_control_edge`, y la ausencia de puertos
publicados en `web`. Esto evita que la indentación del heredoc altere el
código Python.

**Estado:** causa identificada por el log y por inspección del bloque
compartido. La ejecución se realizó con `DEPLOY_TEST=false`; por tanto,
la etapa mutante `Desplegar web TEST` no debía ejecutarse. No hay evidencia
de cambios en contenedores, MariaDB, `config.inc.php`, volúmenes
persistentes ni PROD. La sustitución de Python se ha propuesto, pero aún
no se ha reportado una nueva ejecución que confirme que la validación
remota completa las seis comprobaciones.


## Validación completa y primer despliegue automatizado de OJS web en TEST (4-dic-2026)

El administrador ejecutó el job `despliegue-revista-test` primero con
`DEPLOY_TEST=false`, confirmando que la ruta de validación termina
correctamente sin entrar en la etapa mutante. Después lo ejecutó con
`DEPLOY_TEST=true`; la ejecución compartida terminó en `SUCCESS`.

En la ejecución con despliegue se verificaron los siguientes elementos:

- **Manifiesto:** Copy Artifact recuperó un artefacto del job constructor
  `revista-xitle`, build #7. El Pipeline validó OJS `3.5.0-6`,
  commit de aplicación
  `21ae67c0dbfaf318b012d88f3df514cc1769188c` y la imagen
  `git.infra.encit.unam.mx/encit/revista` fijada por digest
  `sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.
- **Registry:** autenticación correcta con la credencial de Registry y
  confirmación de que la imagen existe por digest.
- **Validación remota:** SSH estricto a `deploy@10.129.100.2` con
  `control-deploy-ssh`. Pasaron las seis comprobaciones: directorio y
  archivos; rutas persistentes y configuración; redes Docker;
  `docker compose config --quiet`; verificación JSON de servicios,
  imagen, redes y ausencia de puertos publicados en `web`; y cierre
  correcto de la validación remota.
- **Despliegue:** el host TEST informó que la imagen objetivo fue
  descargada (`Pulled`) y que
  `docker compose up -d --no-deps --pull never web` dejó el contenedor
  `encit-revista-test-web-1` en estado `Running`.
- **Verificación funcional:** la comprobación dentro del contenedor
  devolvió HTTP `302`; el script reportó `health=none`, coherente
  con la ausencia de HEALTHCHECK previamente inspeccionada, que no se
  considera un fallo. El stage terminó con
  `DESPLIEGUE TEST CORRECTO: sólo web actualizado.`

La imagen efectiva anterior ya correspondía al mismo digest que la imagen
objetivo. Por ello, esta ejecución confirma que el flujo de descarga,
recreación/actualización limitada a `web` y verificación HTTP terminó
correctamente, pero **no demuestra un cambio entre dos versiones distintas
de la imagen ni valida un rollback real**.

### Incidencia en el mensaje final del Pipeline

Aunque el stage de despliegue terminó correctamente, el bloque
`Declarative: Post Actions` imprimió
`VALIDACIÓN CORRECTA. No se realizó despliegue.`. Ese mensaje es
incorrecto para una ejecución con `DEPLOY_TEST=true`: el log demuestra
que se ejecutaron `pull` y `up` y que la verificación funcional pasó.
Debe ajustarse la condición/mensaje de `post` para distinguir entre
validación sin despliegue (`DEPLOY_TEST=false`) y despliegue TEST
realizado (`DEPLOY_TEST=true`), sin reportar como desplegado cuando
la etapa mutante no se haya ejecutado o haya fallado.

**Estado:** primer despliegue automatizado de OJS web en TEST confirmado
por el log de Jenkins, con resultado global `SUCCESS`. La ejecución
reportada sólo actualizó el servicio `web`; no hay evidencia en el log
de operaciones sobre MariaDB, `config.inc.php`, volúmenes persistentes
ni PROD. No se afirma que se haya probado rollback ni que se haya
actualizado a un digest distinto. La advertencia de Docker sobre
credenciales almacenadas sin cifrar en
`/var/jenkins_home/.docker/config.json` permanece como mejora de
seguridad pendiente (configurar un credential helper).

## Corrección y comprobación de los mensajes `post` de `despliegue-revista-test` (4-dic-2026)

El administrador compartió las salidas de dos ejecuciones del job
`despliegue-revista-test` después de ajustar el bloque Declarative Pipeline
`post`:

- Con `DEPLOY_TEST=false`: `VALIDACIÓN TEST CORRECTA. No se realizó despliegue.`
- Con `DEPLOY_TEST=true`: `DESPLIEGUE TEST CORRECTO. Verificación funcional completada.`

Las dos salidas confirman que los mensajes distinguen el modo de validación
del modo de despliegue y corrigen el mensaje anterior, que afirmaba
incorrectamente que no hubo despliegue incluso cuando `DEPLOY_TEST=true`.

**Alcance de la evidencia:** se documentan las salidas compartidas por el
administrador. Esta sesión no dispone de acceso de escritura a la instancia
Gitea `git.infra.encit.unam.mx`; por ello, no se afirma que el archivo
`Jenkinsfile` de `encit/encit-infrastructure` haya sido guardado o
modificado desde aquí. La persistencia del bloque en la configuración de
Jenkins debe comprobarse en el repositorio/ítem correspondiente. No se
ejecutó nuevamente el job como parte de esta actualización documental ni
se realizaron operaciones de despliegue adicionales.


## Versionado del Pipeline y despliegue automatizado de OJS web en TEST (4-dic-2026)

El administrador incorporó el Pipeline del job `despliegue-revista-test` al
repositorio Gitea `encit/encit-infrastructure`, rama `main`, en la ruta
`repos/revista/ci/Jenkinsfile.deploy-test`. El push reportado avanzó
`main` de `c441ebe` a `68bb81f`; Jenkins confirmó posteriormente el
checkout del commit completo
`68bb81f20c5165ed6d2123539d7a9f7e9a4f7c71`. El job dejó de depender
del bloque Pipeline inline y quedó configurado como **Pipeline script from
SCM**, usando el repositorio de infraestructura, la rama `main` y esa
ruta de Jenkinsfile. La credencial de lectura utilizada fue
`gitea-infrastructure-read`.

### Validación sin despliegue

La primera ejecución desde SCM se realizó con `SOURCE_BUILD=7` y
`DEPLOY_TEST=false`, y terminó en `SUCCESS`. El log confirma:

- Checkout del Jenkinsfile desde el commit `68bb81f...`.
- Recuperación de `release-manifest.json` de `revista-xitle`, build #7,
  y validación de OJS `3.5.0-6`, commit de aplicación
  `21ae67c0dbfaf318b012d88f3df514cc1769188c` e imagen fijada por digest
  `sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.
- Autenticación y localización de la imagen en Registry.
- Conexión SSH estricta a `deploy@10.129.100.2` y finalización de las seis
  comprobaciones remotas: archivos, rutas persistentes/configuración, redes,
  resolución estática de Compose y verificación de servicios, imagen y puertos.
- La etapa **Desplegar web TEST** fue omitida por la condición
  `DEPLOY_TEST=false`. El mensaje final fue
  `VALIDACIÓN TEST CORRECTA. No se realizó despliegue.`

Esta ejecución valida la integración SCM y el modo de comprobación sin
despliegue; no realizó operaciones mutables sobre servicios.

### Ejecución con despliegue

En una segunda ejecución, con `SOURCE_BUILD=7` y
`DEPLOY_TEST=true`, el log compartido por el administrador terminó en
`SUCCESS` a las 13:39:33. Se repitieron correctamente la validación del
manifiesto, la verificación de Registry y las seis comprobaciones remotas.
La etapa **Desplegar web TEST** ejecutó en el host TEST:

- Captura de la referencia anterior del contenedor `web`.
- `docker compose pull web`, que informó `Pulled`.
- `docker compose up -d --no-deps --pull never web`, que informó el
  contenedor `encit-revista-test-web-1` en estado `Running`.
- Verificación dentro del contenedor con el hostname permitido
  `xitle.test.encit.unam.mx`: respuesta HTTP `302` y
  `health=none`. La ausencia de healthcheck es consistente con la
  configuración inspeccionada anteriormente y no se trató como fallo.

El stage informó
`DESPLIEGUE TEST CORRECTO: sólo web actualizado.`; el bloque `post`
confirmó
`DESPLIEGUE TEST CORRECTO. Verificación funcional completada.`

### Alcance y limitaciones de la evidencia

La referencia anterior capturada y la imagen objetivo eran exactamente la
misma: `git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.
Por ello, el resultado acredita que el flujo automatizado de pull/up y la
verificación funcional terminaron correctamente, pero no demuestra un
cambio entre versiones distintas de la imagen ni prueba un rollback real.
La salida `Running` tampoco permite afirmar por sí sola que Compose
recreara el contenedor.

El log sólo muestra operaciones dirigidas al servicio `web`; no hay
evidencia de cambios en MariaDB, `config.inc.php`, volúmenes persistentes
ni en PROD. No se ejecutó ninguna operación en producción.

Persisten dos advertencias no bloqueantes observadas en el log:

- Jenkins indica que no encuentra la instalación Git configurada con el
  nombre seleccionado y utiliza la instalación predeterminada; el checkout
  se completó correctamente.
- Docker advierte que las credenciales de Registry quedaron almacenadas sin
  cifrar en `/var/jenkins_home/.docker/config.json`. Se recomienda
  configurar un credential helper y revisar el ciclo de vida de ese archivo.

El mensaje de Gitea sobre no publicar assets porque el origen no es
`GiteaSCMSource` apareció al final, después de `End of Pipeline`, y no
alteró el resultado `SUCCESS`.

**Estado:** Jenkinsfile versionado y consumido desde Gitea; modo de
validación sin despliegue y ejecución de despliegue TEST completados con
resultado `SUCCESS`. Se confirma la verificación HTTP del servicio web
con la imagen del build #7, sin afirmar actualización a un digest diferente
ni rollback probado. No se realizaron cambios en PROD.
