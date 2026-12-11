# Preparación del pipeline de promoción de Revista Xitle a PROD

**Fecha de incorporación documental:** 9 de diciembre de 2026
**Estado:** diseño y validación estática parcial; no está habilitado para ejecución productiva. Requiere completar el orquestador y sus pruebas, resolver la autenticación privilegiada del Registry, restringir la aprobación y confirmar respaldos restaurables/ventana de mantenimiento.
**Alcance:** preparación del flujo Jenkins; no se ejecutó promoción ni se modificó PROD.

## 1. Fuentes y datos confirmados

El administrador confirmó como directorio de despliegue de producción:

```text
/srv/encit/apps/revista/prod
```

También compartió los nombres de las variables del `.env` real. No se copiaron valores de contraseñas, credenciales SMTP ni otros secretos a este documento o al Jenkinsfile.

La referencia `OJS_IMAGE` reportada para el `.env` de PROD es:

```text
git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13
```

Esta referencia coincide con el digest del manifiesto del build #7 y con el digest validado en el despliegue TEST. El valor del `.env` no demuestra por sí solo qué imagen ejecutan actualmente los contenedores de PROD; el preflight propuesto contrasta el `.Config.Image` real de cada contenedor con el `.env`.

El Compose recibido declara el proyecto `encit-revista-prod` y cuatro servicios:

| Servicio | Imagen | Tratamiento propuesto |
|---|---|---|
| `web` | `OJS_IMAGE` | Promover |
| `worker` | `OJS_IMAGE` | Promover |
| `scheduler` | `OJS_IMAGE` | Promover |
| `db` | MariaDB 11.8.9 fijada por digest | No modificar |

Los tres servicios OJS comparten `config.inc.php`, archivos privados, `public` y `cache`. La configuración se monta como sólo lectura. La base MariaDB utiliza su propio volumen persistente.

No existe `deploy/production/.env.example` en el repositorio Gitea `encit/revista`, según confirmó el administrador. El pipeline no depende de ese archivo ni propone crearlo.

## 2. Diseño del pipeline

Archivo preparado para el repositorio Gitea `encit/encit-infrastructure`:

```text
repos/revista/ci/Jenkinsfile.deploy-prod
```

Job independiente propuesto: `promocion-revista-prod`.

Parámetros:

- `SOURCE_BUILD`: build de `revista-xitle` del que se obtiene `release-manifest.json` (valor inicial 7).
- `PROMOTE_PROD`: booleano con valor predeterminado `false`.

Etapas:

1. Recuperar y validar el manifiesto: repositorio, rama `main`, commit, versión OJS `3.5.0-6`, tag y digest.
2. Verificar que el digest existe en Gitea Container Registry.
3. Confirmar por SSH estricto que TEST ejecuta el mismo digest del manifiesto.
4. Ejecutar preflight de sólo lectura en PROD: Compose, servicios, redes, imagen MariaDB, montajes, `config.inc.php` instalado, estado de MariaDB y referencias de imagen en ejecución.
5. Comparar la imagen real de `web`, `worker` y `scheduler` con el valor de `OJS_IMAGE` del `.env`. Si los tres ya ejecutan el digest objetivo, terminar como no-op.
6. Si `PROMOTE_PROD=true` y el digest es distinto, solicitar aprobación manual y referencias de respaldo y ventana de mantenimiento.
7. Descargar el digest y actualizar coordinadamente `web`, `worker` y `scheduler` con `--no-deps`. No se selecciona `db`.
8. Cambiar únicamente `OJS_IMAGE` en el `.env`, preservando el resto del archivo y sus metadatos. Si falla la promoción o la verificación, restaurar el valor anterior y los tres servicios usando la imagen anterior que el preflight comprobó localmente.

La comprobación funcional propuesta verifica que los tres contenedores estén activos y usen el mismo ID de imagen; para `web`, comprueba además una respuesta HTTP interna 2xx/3xx. No acredita ejecución funcional de trabajos del worker o scheduler ni sustituye una comprobación pública HTTPS posterior.

## 3. Límites de seguridad y persistencia

- La promoción utiliza el digest del manifiesto; no reconstruye la imagen en PROD.
- No ejecuta `docker compose down`, no elimina contenedores de base de datos ni utiliza `--remove-orphans`.
- La operación Compose selecciona exclusivamente `web`, `worker` y `scheduler`, con `--no-deps`.
- No modifica `config.inc.php`, la base de datos ni los directorios persistentes.
- El preflight exige que `db` esté `healthy` y que el `.env` coincida con la imagen que realmente ejecutan los tres servicios OJS.
- El cambio de `.env` se limita a la línea `OJS_IMAGE`; el resto de las variables permanece sin cambios.
- El pipeline fija la versión OJS `3.5.0-6`. Una actualización de versión OJS o una migración de esquema requiere revisar por separado el contrato del manifiesto y el procedimiento de actualización de base de datos.

## 4. Validación realizada sobre el archivo preparado

Validaciones locales estáticas:

- Los cuatro bloques de shell del Jenkinsfile pasaron `bash -n` después de aplicar el escape de cadenas de Groovy.
- Los tres scripts Bash remotos pasaron `bash -n`.
- Los bloques Python embebidos pasaron compilación sintáctica.
- El Compose recibido se pudo analizar como YAML y se contrastó la estructura de servicios e imágenes con las condiciones del pipeline.

**Límite:** el entorno de preparación no dispone de Groovy ni de un Jenkins Pipeline Linter. Por tanto, no se afirma que el Jenkinsfile completo haya pasado compilación Groovy ni validación en Jenkins. Tampoco se creó el Job, no se ejecutó el pipeline, no se abrió una conexión SSH a PROD y no se modificó ningún servicio o archivo de producción.

## 5. Cinco prerrequisitos pendientes antes de habilitar la promoción

1. **SSH de producción: RESUELTO.** Se completó una conexión autenticada desde Jenkins mediante `sshagent` dentro de `node`, con `BatchMode=yes` y `StrictHostKeyChecking=yes`. La cuenta remota respondió como `deploy` (UID/GID 1001; grupos `deploy` y `docker`) y el daemon Docker respondió `29.7.2`. La prueba confirma que la credencial Jenkins utilizada permite autenticarse contra `10.129.101.2`. Se mantiene el uso de verificación estricta de host.
2. **Registry desde PROD: RESUELTO.** El administrador ejecutó en el host `produccion`, como usuario `deploy`, `docker manifest inspect` sobre el digest objetivo y obtuvo `REGISTRY_PROD_OK`. La consulta confirma que el digest es accesible desde PROD con las credenciales disponibles para esa cuenta. Fue una comprobación de metadatos: no ejecutó `docker pull`, no descargó la imagen y no modificó credenciales, contenedores ni archivos.
3. **Actualización segura de `.env`: PENDIENTE DE DISEÑO.** Se confirmó en PROD que /srv/encit/apps/revista/prod/.env pertenece a root:root y tiene modo 600; los directorios de la ruta también pertenecen a root. deploy no puede leer ni modificar directamente el archivo. No se identificaron reglas sudo relacionadas con deploy ni auxiliares existentes para OJS/Revista. No se deben cambiar propietario, grupo, ACL ni permisos del .env para satisfacer el pipeline. Se diseñará un auxiliar root-owned, limitado a validar y sustituir exclusivamente OJS_IMAGE, con escritura atómica, conservación de propietario/modo y manejo de errores/recuperación. La autorización sudo, si se utiliza, deberá permitir invocar únicamente ese auxiliar y con argumentos estrictamente validados. Como deploy pertenece al grupo docker, esta medida reduce errores operativos, pero no crea una frontera de seguridad frente a una cuenta deploy comprometida. No se ha creado el auxiliar, modificado sudoers ni tocado el .env real.
4. **Aprobación restringida en Jenkins:** el borrador contiene un paso `input`, pero todavía no restringe `submitter` a usuarios/grupo autorizados. Antes de habilitarlo debe identificarse el grupo o las cuentas autorizadas e incorporarse la restricción al Jenkinsfile. Sin esa configuración, el borrador no se considera apto para PROD.
5. **Respaldo y ventana de mantenimiento:** antes de aprobar una promoción debe existir un respaldo reciente y restaurable de la base de datos y los archivos editoriales, además de una ventana autorizada. El pipeline solicita referencias, pero no crea ni verifica los respaldos ni valida la autorización de la ventana.

### 5.1. Avance de la comprobación SSH (9-dic-2026)

El administrador ejecutó comprobaciones de sólo lectura en el host de producción y en el contenedor Jenkins:

- En PROD existe el usuario del sistema `deploy` (UID 1001, GID 1001) y pertenece al grupo `docker` (GID 989). Los directorios `/home/deploy` y `/home/deploy/.ssh` tienen permisos 700; `authorized_keys` pertenece a `deploy:deploy` y tiene permisos 600.
- La clave pública autorizada en PROD, identificada como `jenkins-production-deploy`, tiene huella ED25519 `SHA256:yuxsqvMbai64aP8SXZC1ru6xCgu6kJ058eX3LFf13Q0`.
- En `pruebas` se localizaron `production-deploy-ed25519` y `production-deploy-ed25519.pub`. La huella derivada de la clave privada coincide con la huella de la clave pública autorizada en PROD. No se documenta ni almacena el material privado.
- La clave pública ED25519 del host PROD tiene huella `SHA256:5AAqf/LsYKOBpvI81iQKNhcB7IrD2GiR286bFTXW5yk`. La misma huella se obtuvo desde el contenedor Jenkins mediante `ssh-keyscan` y se contrastó con la clave leída directamente en PROD.
- El host `10.129.101.2` quedó registrado en `/var/jenkins_home/.ssh/known_hosts`; `ssh-keygen -F` lo encontró en la línea 3.

**Resultado parcial:** se validaron el usuario remoto, la clave pública autorizada, la correspondencia del par de claves y la identidad del host. El administrador indicó inicialmente que no existía la credencial Jenkins con ID `production-deploy-ssh`; posteriormente se intentó una prueba con `sshagent`, pero el resultado no permite confirmar si la credencial ya fue creada o está disponible. Este identificador es el ID de una credencial de Jenkins, no un usuario del sistema operativo; el usuario remoto real es `deploy`.

Se ejecutó primero desde el contenedor Jenkins una conexión SSH directa sin indicar `-i`, sin cargar un agente SSH y sin invocar un Pipeline con la credencial Jenkins. El resultado fue `Permission denied (publickey,password)`. Esta prueba **no valida ni descarta** la clave privada localizada en `pruebas`, porque no se demostró que el cliente SSH del contenedor la estuviera utilizando.

No se cambió `authorized_keys`, no se copió la clave privada al contenedor, no se creó la credencial y no se modificó ningún servidor durante estas comprobaciones.

### 5.2. Diagnóstico del primer intento con `sshagent` en Jenkins (9-dic-2026)

El administrador compartió el log de una ejecución de Pipeline que invocó `sshagent` directamente, sin envolverlo en un bloque `node`. Jenkins devolvió:

```text
MissingContextVariableException: Required context class hudson.FilePath is missing
Perhaps you forgot to surround the sshagent step with a step that provides this, such as: node
```

El error corresponde al contexto de ejecución del Pipeline: `sshagent` requiere un agente y un espacio de trabajo (`hudson.FilePath`). **No es un rechazo de autenticación SSH** y la ejecución terminó antes de ejecutar el comando remoto. Por tanto, no confirma ni descarta la validez de la credencial.

La prueba debe repetirse con el paso `sshagent` dentro de `node`, por ejemplo:

```groovy
node {
    stage('Probar SSH a PROD') {
        sshagent(credentials: ['production-deploy-ssh']) {
            sh '''
                set -eu
                ssh -o BatchMode=yes \\
                    -o StrictHostKeyChecking=yes \\
                    deploy@10.129.101.2 \\
                    'id && docker version --format "{{.Server.Version}}"'
            '''
        }
    }
}
```

El comando sólo consulta la identidad remota y la versión del motor Docker; no modifica PROD. Debe utilizarse el ID exacto de la credencial configurada en Jenkins. Si la prueba vuelve a fallar, se debe analizar el nuevo error para distinguir entre credencial inexistente/no accesible, clave rechazada o problema de conexión.


### 5.3. Prueba SSH autenticada desde Jenkins (9-dic-2026)

El administrador ejecutó la prueba corregida con `sshagent` dentro de `node`. El comando remoto se ejecutó correctamente y devolvió:

```text
uid=1001(deploy) gid=1001(deploy) groups=1001(deploy),989(docker)
29.7.2
```

El Pipeline terminó con `Finished: SUCCESS`. Esto confirma que Jenkins pudo utilizar la credencial SSH configurada para autenticarse como `deploy@10.129.101.2`, que la cuenta pertenece al grupo `docker` y que el daemon remoto respondió con Docker Engine `29.7.2`. La conexión se realizó con `BatchMode=yes` y `StrictHostKeyChecking=yes`.

La línea final `[Gitea] do not publish assets due to source being no GiteaSCMSource` corresponde al paso de publicación de activos del plugin y no cambia el resultado de la prueba: Jenkins reportó `SUCCESS`.

**Conclusión:** queda resuelto el prerrequisito 1 (SSH de producción). Esta validación fue de sólo lectura: no modificó servicios, imágenes, configuración, archivos ni datos de PROD. La pertenencia de `deploy` al grupo `docker` otorga capacidad operativa equivalente a privilegios elevados sobre el motor Docker; debe tratarse como acceso administrativo.

**Pendientes en ese momento:** el mecanismo seguro para actualizar el archivo `.env` root-only, la restricción de la aprobación manual en Jenkins y la existencia de respaldos restaurables junto con una ventana de mantenimiento autorizada. El acceso al Registry quedó validado posteriormente y se documenta en la sección 5.4.


### 5.4. Acceso al Registry desde PROD (9-dic-2026)

El administrador ejecutó en el host `produccion`, como usuario `deploy`, la consulta del manifiesto del digest de OJS:

```text
REGISTRY_PROD_OK: el digest es accesible desde PROD
```

Digest consultado:

```text
git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13
```

**Resultado:** queda resuelto el prerrequisito 2. PROD puede consultar los metadatos del digest con el contexto de autenticación disponible para `deploy`. La prueba utilizó `docker manifest inspect`; no realizó `docker pull`, no descargó la imagen y no cambió credenciales, contenedores, configuración ni archivos.

Esta comprobación no demuestra todavía que el host pueda descargar todas las capas de la imagen ni que el procedimiento de promoción funcione de extremo a extremo. No se ha ejecutado ninguna operación de despliegue.

**Pendientes:** continúan abiertos los prerrequisitos 3 (mecanismo seguro para actualizar el `.env` root-only), 4 (restricción de la aprobación manual en Jenkins) y 5 (respaldos restaurables y ventana de mantenimiento autorizada).


### 5.5. Inspección de protección del archivo .env en PROD (9-dic-2026)

El administrador compartió la salida de inspecciones de sólo lectura en el host produccion:

- namei -l /srv/encit/apps/revista/prod/.env confirmó que los directorios de la ruta y el archivo pertenecen a root:root; el archivo aparece como -rw-------.
- stat confirmó propietario root, grupo root y modo 600.
- La identidad remota deploy es UID/GID 1001 y pertenece a los grupos deploy y docker.
- La primera consulta de sudo -n -l no pudo completarse: se solicitó contraseña y la autenticación falló. Esto no demuestra que sudo esté deshabilitado, pero tampoco acredita autorización sudo para deploy.
- En una sesión administrativa, la consulta de ACL falló porque getfacl no está instalado. Por el uso de set -e, las consultas siguientes de esa ejecución no llegaron a ejecutarse.
- En una ejecución posterior, el administrador informó que no hubo coincidencias en las reglas sudo de /etc/sudoers y /etc/sudoers.d para deploy, OJS, Revista o ENCiT.
- La búsqueda de auxiliares encontró únicamente /usr/local/sbin/encit-certbot-renew.sh y /usr/local/sbin/encit-certbot-monitor.sh, ambos root:root con modo 750. No se encontró auxiliar existente para OJS/Revista.

**Conclusión:** se confirma la protección root-only del .env. La ACL no pudo inspeccionarse porque falta la utilidad getfacl; no se debe inferir que no existan ACL a partir de esa falla. No se instalaron paquetes, no se modificaron permisos, propietarios, ACL, sudoers, archivos ni servicios.

**Diseño pendiente:** crear y revisar un auxiliar root-owned que sólo acepte una referencia OJS por digest y modifique exclusivamente OJS_IMAGE. Debe validar estrictamente el valor, rechazar variables duplicadas o formatos inesperados, preservar el resto del contenido, conservar root:root y modo 600, escribir mediante archivo temporal en el mismo sistema de archivos y reemplazo atómico, y fallar sin cambios ante cualquier condición no prevista. La política sudo debe autorizar únicamente ese auxiliar y no un shell, editor, cp, tee o escritura general del archivo. Se debe recordar que el grupo docker concede a deploy capacidad equivalente a root sobre el daemon; por ello, el auxiliar es principalmente una salvaguarda operativa y no una barrera frente a una cuenta comprometida.


### 5.6. Diseño y revisión del auxiliar para OJS_IMAGE (9-dic-2026)

Se elaboró un borrador de auxiliar Python 3 para la ruta fija `/srv/encit/apps/revista/prod/.env`, con ubicación propuesta `/usr/local/sbin/encit-revista-set-image`. Su interfaz recibe dos argumentos: digest SHA-256 esperado y digest SHA-256 nuevo. El auxiliar construye internamente la referencia completa del Registry, de modo que no acepta repositorios ni nombres de imagen arbitrarios.

El contrato propuesto limita la operación a la variable `OJS_IMAGE`: comprobar formato de ambos digests, propietario/grupo `root:root`, modo `600`, archivo regular y sin enlaces adicionales; exigir exactamente una definición de `OJS_IMAGE`; comparar el digest actual con el esperado; conservar el resto del archivo byte por byte; crear un temporal en el mismo directorio; aplicar `root:root` y modo `600`; sincronizar y reemplazar atómicamente; y limpiar temporales ante fallos. La salida no debe revelar valores del `.env`.

**Corrección pendiente en el borrador:** la detección de la definición debe rechazar también variantes ambiguas como espacios iniciales, `OJS_IMAGE =` o `export OJS_IMAGE=`, en lugar de contar únicamente líneas que comiencen exactamente con `OJS_IMAGE=`. Sólo se aceptará una línea simple con la sintaxis esperada. El borrador aún requiere pruebas automatizadas en un entorno aislado antes de considerarse revisado para instalación.

**Hallazgo de integración:** la cuenta `deploy` no puede leer el `.env` root-only. Docker Compose necesita leer ese archivo para resolver interpolaciones al procesar el proyecto. Por ello, cambiar el valor mediante el auxiliar no basta para que los comandos Compose ejecutados directamente como `deploy` funcionen. No se deben ampliar permisos del `.env`. Debe diseñarse por separado un wrapper root-owned que ejecute exclusivamente las operaciones Compose previstas, con directorio, archivo Compose, proyecto y servicios fijos; no se debe conceder un shell root ni autorización irrestricta para ejecutar Docker como root.

La pertenencia de `deploy` al grupo `docker` ya concede capacidad equivalente a root sobre el daemon; por ello, el auxiliar y el wrapper son controles de procedimiento y reducción de errores, no una frontera de seguridad frente a una cuenta comprometida.

**Estado:** diseño preliminar; no se instaló el auxiliar, no se creó regla sudoers, no se leyó ni modificó el `.env`, no se ejecutó Docker Compose y no se modificó PROD. La promoción sigue bloqueada por los prerrequisitos 3, 4 y 5.

### Verificación posterior a una futura promoción

Después de una promoción debe comprobarse desde el exterior `https://xitle.encit.unam.mx/` y revisarse la ejecución efectiva de worker y scheduler. El smoke test interno del pipeline no cubre esos dos puntos. Esta verificación es posterior a la promoción y no sustituye los cinco prerrequisitos anteriores.

## 6. Estado de GitHub y alcance documental

Antes de incorporar este documento, el 9-dic-2026 se verificó que el PR #5 (`docs/estado-produccion-xitle-2026-12-04` → `main`) continuaba abierto y sin fusionar. Su HEAD era `ef32b746bd7b5b240dfd9791fc2fc57d94bc65eb`; la rama existía y contenía los dos archivos previos `docs/08_CHECKLIST_GO_LIVE.md` y `docs/21_VALIDACION_HTTPS_XITLE.md`. Se comprobó el SHA de ambos archivos antes de escribir.

Este documento se incorpora a la rama del PR #5 mediante un commit independiente. El Jenkinsfile de promoción permanece como borrador local: no se publicó en Gitea, no se creó el Job en Jenkins y no se ejecutó ningún pipeline de PROD. El PR no se fusiona como parte de esta autorización.


### 5.7. Diseño del orquestador Compose y de las pruebas automatizadas (9-dic-2026)

Se revisó la integración entre el auxiliar que cambia OJS_IMAGE y Docker Compose. Para evitar una ventana de concurrencia entre ambas operaciones, la recomendación es consolidarlas en un único orquestador root-owned, propuesto como:

    /usr/local/sbin/encit-revista-release

Interfaz prevista:

    encit-revista-release status
    encit-revista-release promote <digest-esperado> <digest-nuevo>
    encit-revista-release restore <digest-esperado> <digest-anterior>

- status: devuelve sólo el digest de OJS_IMAGE y el estado resumido de web, worker y scheduler. Nunca imprime el contenido del .env, variables de entorno, configuración Compose expandida ni credenciales.
- promote: valida los SHA-256, comprueba que el digest actual sea el esperado, cambia exclusivamente OJS_IMAGE, descarga la imagen y actualiza los tres servicios. Verifica que queden activos y asociados a la imagen objetivo. Si falla después de cambiar la configuración, intenta restaurar el digest y los servicios anteriores; informa si la recuperación también falla.
- restore: recuperación explícita e idempotente con comparación optimista. Sólo cambia del digest esperado al anterior si el estado actual coincide. No acepta nombres de imagen, rutas ni servicios suministrados por Jenkins.

El orquestador mantiene un único bloqueo exclusivo flock durante toda la operación, incluido el cambio atómico del .env, pull, up y verificación. La edición del archivo debe ser una función interna del orquestador o compartir exactamente el mismo bloqueo; no deben existir dos mecanismos independientes que permitan carreras.

**Contrato fijo de Compose**

- Ejecutable: ruta absoluta y verificada de Docker CLI.
- Proyecto: encit-revista-prod.
- Directorio de trabajo, archivo Compose y archivo de interpolación: rutas absolutas fijas bajo /srv/encit/apps/revista/prod. El .env sólo lo lee el proceso privilegiado.
- Servicios permitidos: lista constante web, worker, scheduler.
- Secuencia: docker compose ... pull web worker scheduler; después docker compose ... up -d --no-deps --pull never web worker scheduler.
- No usar down, --remove-orphans, --include-deps ni seleccionar db. No modificar ni recrear deliberadamente la base de datos.
- Construir el entorno del proceso con lista permitida y eliminar variables externas que desvíen Docker/Compose, por ejemplo DOCKER_HOST, DOCKER_CONTEXT, COMPOSE_FILE, COMPOSE_PROJECT_NAME y COMPOSE_PROFILES. Jenkins no suministra rutas ni variables Compose.
- Validar propietario, modo y tipo del orquestador, directorios, Compose y .env; rechazar symlinks, rutas inesperadas y archivos modificables por usuarios no privilegiados.
- Usar el socket Docker local esperado. Filtrar stdout/stderr para no revelar secretos ni configuración expandida. La salida estructurada sólo informa acción, digest, servicios y resultado.

La comprobación posterior inspecciona los tres contenedores, verifica que estén en ejecución y que sus imágenes correspondan al digest solicitado. La respuesta HTTP interna de web puede añadirse si se fija una URL de health/smoke test ya disponible. No afirmar que worker o scheduler procesaron tareas correctamente sólo porque sus contenedores estén activos; esa validación funcional seguirá siendo posterior y separada.

**Autenticación del Registry: bloqueo adicional**

La consulta docker manifest inspect validada previamente se realizó como deploy; no demuestra que el proceso privilegiado pueda descargar capas. El orquestador no debe reutilizar sin validación el DOCKER_CONFIG modificable por deploy: un config.json con credHelpers o credsStore puede hacer que Docker invoque programas auxiliares durante una operación privilegiada.

Antes de instalarlo se debe definir autenticación de Registry disponible para root, con configuración y permisos administrados, sin exponer contraseñas en argumentos, logs o variables Jenkins. Se debe comprobar que no invoque helpers no confiables y ejecutar una descarga real en un entorno aislado. manifest inspect no sustituye esa prueba. No se ha realizado docker pull en PROD.

**Autorización sudo propuesta**

Si se aprueba, sudo debe permitir a deploy invocar únicamente el orquestador; no shell root, Docker/Compose genérico, editores ni escritura libre del .env. Como sudoers no valida la semántica de argumentos, el programa debe rechazar cualquier acción, cantidad de argumentos, digest o sintaxis fuera del contrato. Ejecutable y módulos root-owned, no modificables por deploy; modo previsto del ejecutable 0750. Es un control de procedimiento: la pertenencia de deploy al grupo docker sigue otorgando capacidad equivalente a root sobre el daemon.

**Flujo Jenkins previsto**

1. Obtener del manifiesto el digest inmutable y comprobar que TEST ejecuta el mismo.
2. Ejecutar status por SSH y capturar el digest anterior, sin recibir el .env.
3. Ejecutar preflight y solicitar aprobación manual restringida a las cuentas/grupo autorizados.
4. Ejecutar promote <digest-anterior> <digest-objetivo>.
5. Si se interrumpe la conexión o Jenkins no recibe confirmación, no asumir fallo: consultar status y decidir según el digest real.
6. Si se requiere recuperación, ejecutar restore <digest-objetivo> <digest-anterior>; después consultar status y verificar los tres servicios.
7. Registrar digests, servicios, resultado y errores sin registrar .env ni credenciales.

**Pruebas automatizadas requeridas**

Primero se probará en un directorio temporal con .env sintético y ejecutable Docker falso (mock) que registre argumentos y variables. La suite no se conectará al daemon ni a PROD. Se propone Python unittest y pruebas de integración separadas con Docker/Compose en laboratorio.

| Grupo | Casos |
|---|---|
| Argumentos | Acción desconocida, argumentos sobrantes, digest inválido, mayúsculas, longitud incorrecta, repositorio distinto o valor no SHA-256: rechazo sin cambios. |
| Protección del archivo | .env inexistente, symlink, hardlink, directorio inesperado, propietario/modo incorrectos, padre escribible, variable ausente/duplicada o sintaxis ambigua: rechazo seguro. |
| Edición | Sólo cambia OJS_IMAGE; bytes restantes, comentarios, orden, saltos de línea, modo y propietario permanecen idénticos. |
| Concurrencia | Dos procesos simultáneos: uno obtiene el bloqueo y el otro espera o termina sin alterar estado; nunca se intercalan operaciones. |
| Comandos Compose | El mock confirma rutas, proyecto, archivo de entorno y orden fijos; sólo web, worker, scheduler; nunca db, down, --remove-orphans o --include-deps. |
| Entorno | DOCKER_HOST, DOCKER_CONTEXT y COMPOSE_FILE externos no desvían el destino; stdout/stderr no filtran secretos. |
| Fallos | Fallo de pull, up, inspección, timeout, interrupción simulada y fallo de rollback; no afirmar recuperación sin verificarla. |
| Verificación | Servicio ausente, contenedor detenido, digest/ID distinto o smoke test HTTP fallido producen estado no satisfactorio. |
| Idempotencia | Promover al digest activo es no-op; restore con estado inesperado no sobrescribe; status no cambia estado. |
| Sudo | Sólo invocación al binario previsto; argumentos hostiles rechazados; ningún comando permite shell o ejecución arbitraria. |

En integración de laboratorio se usará Compose sintético con variables ficticias, Registry de pruebas y datos desechables. Se comprobará el ciclo de promoción y recuperación, incluida la descarga real de capas con la identidad privilegiada. No se usarán volúmenes ni bases de datos PROD.

**Criterios de aceptación antes de instalación**

1. Suite unitaria completa y repetible, con fallos y concurrencia.
2. Integración de laboratorio con Docker Compose y Registry, incluido rollback.
3. Revisión de código y permisos/propietarios de ejecutables, módulos, lock y configuración Registry.
4. Descarga privilegiada sin credenciales ni helpers controlados por deploy.
5. Ningún log o salida revela valores del .env.
6. Aprobación Jenkins restringida identificada y configurada.
7. Respaldos restaurables y ventana de mantenimiento confirmados.

**Estado:** diseño del orquestador y matriz de pruebas; no se ha escrito ni instalado el ejecutable en PROD, no hay regla sudoers, no se modificó .env, no se ejecutó Compose ni se descargó imagen en PROD. La autorización vigente cubre preparación y validación del diseño, no instalación ni promoción. El prerrequisito 3 sigue pendiente e incluye validar autenticación privilegiada del Registry; los prerrequisitos 4 y 5 también siguen pendientes.


### 5.8. Preparación de PKP|PN y verificación de ZipArchive (10-dic-2026)

Se inició la preparación para instalar el plugin **PKP|PN (PKP Preservation Network)** en los entornos TEST y PROD de Revista Xitle. Esta sección registra los requisitos y el plan; todavía no acredita la instalación del plugin ni la presencia de ZipArchive en las imágenes actualmente desplegadas.

#### Compatibilidad y dependencias identificadas

- La versión desplegada de OJS es 3.5.0-6.
- El repositorio oficial `pkp/pln` publica la versión **PKP|PN 4.0.1-0 para OJS 3.5**. Es la versión candidata que debe fijarse por tag, no descargar `main` ni una referencia mutable.
- El README oficial del plugin declara como requisitos OJS 3.5.0 o superior, soporte PHP cURL y soporte PHP ZipArchive.
- El manual oficial de PHP indica que ZIP debe estar compilado/habilitado en PHP. En la imagen oficial PHP para Docker, la vía habitual de construcción es instalar la biblioteca de desarrollo libzip y compilar la extensión con `docker-php-ext-install zip`; la instrucción definitiva debe integrarse en el Dockerfile actual respetando su base Debian y las etapas existentes.
- La documentación oficial del plugin recomienda Plugin Gallery. Para instalación manual, indica descargar un release compatible o el código de la rama correcta, ejecutar `composer install` en el directorio del plugin, ubicarlo en `plugins/generic/pln` y ejecutar `php lib/pkp/tools/installPluginVersion.php plugins/generic/pln/version.xml` desde la raíz de OJS.

Fuentes oficiales consultadas:
- PKP|PN README: https://github.com/pkp/pln/blob/main/README.md
- Releases PKP|PN: https://github.com/pkp/pln/releases (versión candidata 4.0.1-0 para OJS 3.5)
- Guía PKP PN: https://docs.pkp.sfu.ca/pkp-pn/en/
- Manual PHP Zip: https://www.php.net/manual/en/zip.installation.php

#### Evidencia histórica que no debe confundirse con el estado actual

En la documentación de la inspección anterior de TEST se registró que una imagen local previa reportó la extensión PHP `zip` entre sus módulos (sección 34 de `docs/20_VALIDACION_IMAGEN_OJS_PREFLIGHT_COMPOSE_TEST.md`). Esa observación corresponde a una imagen/etapa anterior y no demuestra que la imagen actualmente referenciada por el digest desplegado en TEST y PROD incluya `ZipArchive`.

Por tanto, el estado de `ZipArchive` en los contenedores actuales de `web`, `worker` y `scheduler` queda **pendiente de comprobación directa**. No se debe instalar paquetes en los hosts Debian: la dependencia corresponde al runtime PHP dentro de la imagen OJS.

#### Estrategia de instalación compatible con imágenes inmutables

1. Inspeccionar el Dockerfile que realmente construye `encit/revista` en Gitea, rama liberable `main`, y comprobar si `zip` ya se compila o habilita. No asumir que el Dockerfile homónimo del repositorio de infraestructura es la fuente efectiva.
2. Consultar en cada entorno el runtime PHP de los tres servicios OJS y comprobar `extension_loaded('zip')` y `class_exists('ZipArchive')`. Registrar digest e imagen efectiva junto con el resultado.
3. Si falta la extensión, modificar el Dockerfile de aplicación para instalar la dependencia de construcción libzip y compilar/habilitar `zip`; comprobar también la biblioteca runtime necesaria. No instalar paquetes directamente en `produccion` ni `pruebas`.
4. Incorporar el plugin desde el release oficial fijado `v4_0_1-0` (o confirmar un release posterior compatible antes de cambiar la versión), conservar su licencia y dependencias Composer. No usar `main` sin pin.
5. Construir una nueva imagen con manifiesto y digest inmutable; ejecutar pruebas de imagen para comprobar PHP, `ZipArchive`, cURL, archivos del plugin y dependencias Composer.
6. Desplegar primero en TEST, actualizando coordinadamente `web`, `worker` y `scheduler` mediante el procedimiento de imagen existente. No tocar MariaDB ni volúmenes.
7. Ejecutar en TEST la instalación/actualización de versión del plugin contra la base TEST mediante el comando oficial indicado por PKP; comprobar el registro del plugin y la interfaz. No aceptar términos ni registrar el journal TEST en PKP PN, ni provocar depósitos de contenido de prueba.
8. Sólo después de validar TEST, preparar la promoción del mismo digest a PROD. La actualización de esquema/registro del plugin en la base PROD es una operación distinta de incorporar archivos a la imagen y requiere ventana, respaldo restaurable y autorización operativa.
9. En PROD, habilitar/configurar el plugin y aceptar los términos de PKP PN únicamente después de la aprobación institucional/editorial correspondiente. La elegibilidad requiere, entre otros criterios, un ISSN y al menos un artículo publicado; comprobarlos para cada revista.

#### Consideraciones operativas y de preservación

- El código del plugin debe formar parte de la imagen versionada. Instalarlo manualmente dentro del filesystem efímero de un contenedor mediante Plugin Gallery no es suficiente como estrategia permanente: una recreación del contenedor puede eliminar esos archivos si no están en un volumen persistente.
- La migración/instalación de versión del plugin afecta la base de datos; debe ejecutarse una sola vez por entorno, de manera controlada, y no durante la construcción de la imagen.
- La activación/configuración de PKP|PN y la aceptación de sus términos no deben automatizarse en TEST.
- PKP PN es un servicio de preservación de largo plazo, no un respaldo operativo de OJS. Se mantienen los respaldos independientes de MariaDB y archivos editoriales.
- La tarea programada del plugin y la transferencia al servidor de staging deben verificarse funcionalmente después de la configuración PROD; la mera presencia de la extensión o del plugin no acredita que se hayan preservado contenidos.

#### Estado al cierre de esta actualización documental

- [x] Confirmar que existe un release oficial PKP|PN para OJS 3.5: 4.0.1-0.
- [x] Identificar los requisitos declarados por el plugin: OJS 3.5+, cURL y ZipArchive.
- [x] Identificar el procedimiento oficial de instalación manual y actualización de versión.
- [ ] Inspeccionar el Dockerfile efectivo de Gitea `encit/revista:main`.
- [ ] Comprobar ZipArchive/cURL en los contenedores actuales de TEST y PROD.
- [ ] Incorporar dependencia y plugin al Dockerfile si hacen falta.
- [ ] Construir, probar y publicar una imagen inmutable.
- [ ] Instalar/actualizar y validar el plugin en TEST sin registrarlo en PKP PN.
- [ ] Aprobar y ejecutar promoción a PROD; aplicar la actualización de base de datos de manera controlada.
- [ ] Obtener aprobación editorial/institucional para aceptar los términos y registrar la revista en PKP PN.

**Alcance de esta actualización:** investigación y documentación únicamente. No se modificó Gitea, Dockerfile, imagen, contenedores, bases de datos, configuración OJS ni servicios TEST/PROD. No se aceptaron términos de PKP PN ni se realizó ningún depósito.


### 5.9. Evidencia de ZipArchive y primer intento de instalación desde OJS (10-dic-2026)

El usuario reportó un intento de instalar **PKP|PN (PKP Preservation Network)** desde el administrador web de OJS. La operación devolvió un error. No se proporcionó el texto literal, código ni captura del error, por lo que la causa permanece **sin determinar**. No debe atribuirse automáticamente a la ausencia de ZipArchive.

#### Comprobación de extensiones en contenedores actuales

Se ejecutó la comprobación de sólo lectura con `php -r` dentro de los contenedores OJS. Los resultados reportados fueron:

| Entorno | Servicio | Contenedor | PHP | ZIP / ZipArchive | cURL |
|---|---|---|---|---|---|
| TEST | web | `encit-revista-test-web-1` | 8.3.37 | SI / SI | SI |
| PROD | web | `encit-revista-prod-web-1` | 8.3.37 | SI / SI | SI |
| PROD | worker | `encit-revista-prod-worker-1` | 8.3.37 | SI / SI | SI |
| PROD | scheduler | `encit-revista-prod-scheduler-1` | 8.3.37 | SI / SI | SI |

Los cuatro contenedores reportaron la misma imagen inmutable:

`git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`

Conclusión: en los contenedores consultados, **ZipArchive y cURL ya están disponibles**. La evidencia cubre TEST web y los tres servicios PROD; no acredita otros contenedores o futuras imágenes.

#### Inspección del Dockerfile de aplicación

El usuario compartió el Dockerfile de la rama local `deploy/ojs-material-2026-12-03`, HEAD `ae3f15ba62678c66c7b9839f07ffe15c1cc39c53`. El archivo contiene:

- En etapa de compilación: instalación de `libzip-dev` y compilación de la extensión PHP `zip` mediante `docker-php-ext-install`.
- En etapa runtime: instalación de `libzip4`, biblioteca compartida requerida por ZIP.
- Copia de las extensiones compiladas y de la configuración PHP desde la etapa de build.

Esto es consistente con la comprobación directa de `ZipArchive` en los contenedores. **No se requiere añadir ZipArchive al Dockerfile de la imagen actualmente identificada**; no hay evidencia que justifique reconstruir la imagen por esa dependencia.

El árbol de trabajo local reportó además `M deploy/testing/compose.yaml`. Ese cambio preexistente no fue inspeccionado ni modificado como parte de esta tarea y debe mantenerse separado.

#### Estado y siguientes pasos de diagnóstico

- [x] Comprobar PHP ZIP y la clase `ZipArchive` en TEST web.
- [x] Comprobar PHP ZIP y la clase `ZipArchive` en PROD web, worker y scheduler.
- [x] Comprobar cURL en los mismos contenedores.
- [x] Revisar el Dockerfile compartido: ya compila ZIP y aporta `libzip4` al runtime.
- [ ] Obtener el mensaje literal/captura del error devuelto por el administrador de OJS.
- [ ] Revisar los logs de OJS/Apache/PHP del instante del intento, con redacción de secretos y datos personales.
- [ ] Identificar si el fallo corresponde a descarga/instalación desde Plugin Gallery, permisos del directorio, conectividad, Composer/dependencias, compatibilidad del release o una operación de base de datos.
- [ ] Confirmar el método reproducible de incorporación del release PKP|PN 4.0.1-0 al artefacto inmutable y validarlo en TEST.
- [ ] Ejecutar la instalación/actualización del plugin en TEST y validar antes de planificar PROD.

**Alcance de esta actualización:** se documentaron resultados proporcionados por el usuario y la inspección del Dockerfile compartido. No se instalaron archivos del plugin, no se modificaron Dockerfiles/repositorios Gitea, imágenes, contenedores, bases de datos ni configuración OJS. No se realizaron operaciones de despliegue en TEST o PROD.


### 5.10. Mensaje literal del intento de instalación desde el administrador OJS (10-dic-2026)

El usuario precisó el texto devuelto por el administrador al intentar instalar PKP|PN:

`Failed to copy plugin to destination folder`

No se indicó todavía si el intento ocurrió en TEST o PROD. El mensaje apunta a un fallo al copiar los archivos del plugin al directorio de destino; es compatible con un problema de permisos/escritura o de ruta/directorio, pero **no identifica por sí solo la causa**. La presencia de `ZipArchive` y cURL comprobada en los contenedores no descarta este tipo de fallo y tampoco demuestra que el directorio de plugins sea escribible por el proceso PHP/Apache.

Siguiente diagnóstico, sin modificar el sistema:

- [ ] Identificar el entorno (TEST o PROD) donde ocurrió el intento.
- [ ] Obtener la ruta de destino configurada/efectiva para los plugins y comprobar propietario, grupo, modo, ACL y permisos de recorrido de cada directorio padre.
- [ ] Identificar el usuario/grupo efectivo del proceso Apache/PHP y comprobar únicamente sus permisos efectivos de escritura sobre el destino.
- [ ] Correlacionar el instante del intento con los logs de OJS, Apache y PHP para obtener el detalle de la operación de copia.
- [ ] No aplicar `chmod 777`, cambios recursivos de propietario/permisos ni modificaciones de configuración antes de confirmar la causa.

**Alcance:** se documenta el mensaje literal reportado. No se ejecutó una nueva instalación, no se inspeccionaron ni cambiaron permisos, ACL, rutas, archivos, contenedores, bases de datos o servicios. La causa sigue pendiente de diagnóstico.


### 5.11. Confirmación del entorno afectado: PROD (10-dic-2026)

El usuario confirmó que el mensaje `Failed to copy plugin to destination folder` se produjo al intentar instalar PKP|PN desde el administrador de **PROD**. Por tanto, el siguiente diagnóstico debe limitarse inicialmente al contenedor web de producción `encit-revista-prod-web-1`, sin intervenir TEST.

La hipótesis prioritaria es un problema de escritura o de resolución/acceso a la ruta de destino del plugin en PROD. Sigue siendo una hipótesis: todavía no se han inspeccionado la ruta efectiva, los montajes, los permisos/ACL ni la identidad efectiva de Apache/PHP. Las comprobaciones previas de ZIP y cURL no determinan estos permisos.

- [x] Identificar el entorno del intento: PROD.
- [ ] Localizar el directorio efectivo `plugins` y la categoría de destino del plugin PKP|PN.
- [ ] Inspeccionar montajes del contenedor web PROD y metadatos de permisos/ACL de la ruta y sus directorios padre.
- [ ] Identificar el usuario/grupo de los procesos Apache/PHP y evaluar su acceso efectivo.
- [ ] Correlacionar el intento con los logs de PROD.

**Alcance:** sólo se recibió la aclaración del entorno y se actualizó esta documentación. No se ejecutaron comandos en PROD ni se modificaron permisos, ACL, rutas, archivos, contenedores, bases de datos o servicios.


### 5.12. Confirmación de permisos de escritura en el destino de plugins PROD (10-dic-2026)

El administrador compartió los resultados de inspecciones de sólo lectura dentro de `encit-revista-prod-web-1`. La prueba se limitó al contenedor web de PROD; no se intervino TEST.

#### Evidencia observada

**Montajes y procesos (sección 5.11):**
- El directorio `/var/www/html/plugins` no aparece entre los montajes del contenedor. Los únicos montajes reportados fueron `config.inc.php`, `/var/ojs-files`, `public` y `cache`.
- El proceso maestro Apache corre como `root`; los procesos trabajadores corren como `www-data:www-data`. La identidad comprobada de `www-data` es UID/GID `33:33`.

**Permisos y propiedad numérica:**
- `/var/www/html`: UID/GID `33:33`, modo `1777`.
- `/var/www/html/plugins`: UID/GID `1000:1000`, modo `775`.
- `/var/www/html/plugins/generic`: UID/GID `1000:1000`, modo `775`.
- La salida de `namei` confirma que los directorios `plugins` y `generic` pertenecen a UID/GID 1000. El contenedor no resolvió esos números a nombres de usuario/grupo y `stat` los mostró como `UNKNOWN:UNKNOWN`; por ello se conserva la identificación numérica y no se atribuye un nombre de cuenta.
- La prueba explícita de escritura ejecutada como `www-data` devolvió `NO ESCRIBIBLE` tanto para `/var/www/html/plugins` como para `/var/www/html/plugins/generic`.

**Sistema de archivos:**
- `findmnt -T /var/www/html/plugins/generic` mostró que la ruta reside en el filesystem `overlay` del contenedor, con opción `rw`.
- `ReadonlyRootfs=false`.
- El filesystem reportó 415 GB totales, 389 GB disponibles y 2 % de uso; los inodos reportaron 1 % de uso.
- `getfacl` no está instalado en el contenedor; por tanto, no se obtuvieron ACL. No se concluye que no existan ACL.

#### Diagnóstico

La causa inmediata del mensaje `Failed to copy plugin to destination folder` queda identificada: el proceso PHP/Apache que ejecuta OJS como `www-data` (UID/GID 33:33) no tiene permiso de escritura en los directorios de destino. Ambos directorios tienen modo `775`, pero pertenecen a UID/GID `1000:1000`; el usuario 33 no es propietario ni se ha demostrado que pertenezca al grupo 1000. La prueba efectiva de escritura confirma el rechazo.

Se descartan como explicación de esta prueba la falta de espacio/inodos y el montaje global de sólo lectura. La ausencia de `plugins` en la lista de montajes indica además que el directorio pertenece al filesystem de la imagen/capa escribible del contenedor, no a un volumen persistente declarado en Docker.

El modo `1777` de `/var/www/html` no concede escritura sobre sus subdirectorios: el sticky bit restringe la eliminación/renombrado de entradas dentro de ese directorio, pero no altera los permisos propios de `plugins` ni `generic`.

#### Implicaciones y corrección por diseñar

- No se recomienda resolverlo con `chmod 777`, ni con cambios recursivos de permisos/propietario.
- Un cambio manual dentro del contenedor sería efímero y no constituiría una solución reproducible: al recrearlo desde la imagen, los metadatos del filesystem volverían a los definidos por ésta.
- La solución permanente debe incorporarse al proceso de construcción de la imagen o a un mecanismo de inicialización controlado y reproducible. Debe otorgar escritura sólo al usuario/grupo que realmente necesita instalar plugins, conservando permisos de lectura/ejecución para el resto.
- Antes de modificar el Dockerfile se debe inspeccionar cómo se crea y copia `/var/www/html/plugins`, por qué termina con UID/GID 1000 y si el mismo patrón afecta otros directorios de código. También debe definirse si la política de operación permitirá instalar plugins desde la interfaz web o si los plugins se incorporarán exclusivamente en imágenes versionadas. Para una imagen inmutable, la segunda opción es más consistente y evita depender de cambios interactivos que se pierdan al recrear el contenedor.
- No se debe cambiar aún propietario, grupo, modo, ACL, Dockerfile, imagen, contenedores ni configuración OJS. La corrección requiere diseño, revisión y autorización antes de aplicarse.

#### Estado

- [x] Identificar el destino de plugins en PROD: `/var/www/html/plugins/generic`.
- [x] Confirmar que el directorio no está montado como volumen independiente.
- [x] Confirmar la identidad efectiva de los procesos Apache trabajadores: `www-data`, UID/GID 33:33.
- [x] Confirmar propietario y modo numéricos de `plugins` y `generic`.
- [x] Confirmar mediante prueba efectiva que `www-data` no puede escribir en ambos directorios.
- [x] Comprobar que el filesystem está en modo lectura/escritura y que hay espacio e inodos disponibles.
- [ ] Inspeccionar el Dockerfile y las instrucciones de copia/propiedad que producen UID/GID 1000 en `plugins`.
- [ ] Definir y revisar la política de instalación de plugins y la corrección reproducible de permisos.
- [ ] Implementar y validar la corrección en una nueva imagen y en TEST, antes de cualquier cambio en PROD.

**Alcance:** se documentaron los resultados proporcionados por el administrador y el diagnóstico derivado. Todas las comprobaciones descritas fueron de sólo lectura. No se modificaron permisos, ACL, archivos, Dockerfile, imágenes, contenedores, bases de datos ni servicios en TEST o PROD.


### 5.13. Inspección del Dockerfile y origen probable de la propiedad UID/GID 1000 en plugins (10-dic-2026)

El administrador compartió la inspección del Dockerfile versionado en la rama local `deploy/ojs-material-2026-12-03`, HEAD `ae3f15ba62678c66c7b9839f07ffe15c1cc39c53`. El árbol reportó un único archivo Dockerfile en la raíz.

#### Instrucciones relevantes observadas

- La etapa `build` parte de la imagen PHP fijada por digest y se ejecuta con el usuario predeterminado `root`.
- Descarga el paquete oficial `ojs-3.5.0-6.tar.gz` desde PKP y verifica su SHA-256 antes de extraerlo.
- Extrae el TAR con `tar -xzf ... --strip-components=1 -C /opt/ojs`, sin opciones de cambio de propietario.
- La etapa runtime copia el árbol completo mediante `COPY --from=build /opt/ojs/ /var/www/html/`, sin `--chown`.
- No hay instrucciones explícitas `USER`, `chown` ni `chmod` dirigidas a `/var/www/html/plugins`. El Dockerfile sí normaliza de forma explícita la propiedad/modo de `config.TEMPLATE.inc.php`, y asigna `www-data:www-data` a `cache`, `public` y `/var/ojs-files`.

#### Explicación técnica

La extracción del TAR se ejecuta como `root`. GNU tar, cuando extrae como root y no se le indica lo contrario, conserva por defecto la propiedad numérica registrada en los miembros del archivo. El `COPY` entre etapas conserva la propiedad numérica existente en el árbol de origen, al no especificarse `--chown`.

Este flujo explica de manera consistente cómo los directorios de código, incluido `plugins`, pueden llegar a la imagen runtime con UID/GID `1000:1000`. Es compatible con la evidencia directa del contenedor PROD (sección 5.12) y no requiere que el Dockerfile asigne explícitamente ese UID/GID.

**Límite de la evidencia:** todavía no se inspeccionaron los metadatos de propietario de los miembros del TAR oficial. Por ello, el origen en los metadatos del paquete es la explicación técnica más probable, no una comprobación directa del contenido del archivo TAR. La inspección compartida corresponde a la rama local indicada; antes de modificar el Dockerfile se debe confirmar que el mismo contenido/commit es la fuente efectiva de la imagen publicada en Gitea.

#### Criterio de corrección a evaluar

La política de imagen inmutable favorece que el código de OJS y sus plugins pertenezca a `root:root`, con permisos de lectura/ejecución adecuados para Apache, y que sólo los directorios que OJS necesita modificar durante la operación (por ejemplo, `cache`, `public` y el directorio privado de archivos) sean escribibles por `www-data`. Los plugins nuevos o actualizados se incorporarían al artefacto versionado, en vez de instalarse interactivamente dentro del contenedor.

Este criterio es una propuesta de diseño, no un cambio aplicado. Antes de fijar permisos concretos se deben revisar los modos de los archivos/directorios del paquete y los requisitos de escritura de OJS 3.5, para no romper scripts ejecutables ni operaciones legítimas.

#### Confirmación directa de los metadatos del TAR oficial

El administrador descargó nuevamente el paquete `ojs-3.5.0-6.tar.gz`, verificó que su SHA-256 fuera `f5b85703b06e45cc82e56ef72b0a8f42a2f75237e5204dbd0146d9730a627c97` (resultado `OK`) e inspeccionó sus miembros con `tar --numeric-owner -tvzf`.

La salida mostró directamente, entre otros:

- `plugins/`: propietario/grupo numéricos `1000/1000`, modo `drwxrwxr-x` (775).
- `plugins/importexport/` y subdirectorios: también `1000/1000`, modo 775.
- Archivos bajo `plugins/importexport/users/`: `1000/1000`, modo `-rw-rw-r--` (664).

Esto confirma que el propietario UID/GID 1000 observado en el contenedor ya viene en los metadatos del TAR oficial verificado; no es una asignación introducida por el Dockerfile. Junto con la extracción como root y el `COPY` sin `--chown`, queda confirmado el mecanismo que lleva esa propiedad a la imagen.

La inspección de Git para comparar el Dockerfile con el commit de la imagen no produjo resultado: `git diff` respondió `Not a git repository`. Por tanto, sigue pendiente comprobar esa correspondencia desde un directorio de trabajo Git válido.

#### Estado

- [x] Inspeccionar el Dockerfile completo de la rama local indicada.
- [x] Confirmar que la extracción del TAR y el `COPY` no especifican una propiedad alternativa.
- [x] Verificar el SHA-256 del TAR oficial.
- [x] Confirmar directamente que los directorios de plugins del TAR pertenecen a UID/GID 1000 y tienen modo 775.
- [ ] Confirmar que el Dockerfile/commit inspeccionado corresponde a la fuente efectiva de la imagen publicada.
- [ ] Revisar modos y requisitos de escritura del árbol OJS y definir una política de plugins inmutables.
- [ ] Implementar la corrección en el Dockerfile, construir una nueva imagen y validar en TEST antes de cualquier cambio en PROD.

 de la rama local indicada.
- [x] Confirmar que la extracción del TAR y el `COPY` no especifican una propiedad alternativa.
- [x] Identificar el mecanismo que conserva los propietarios numéricos desde el paquete hasta la imagen.
- [ ] Inspeccionar los metadatos de propietario de los miembros del TAR oficial verificado por SHA-256.
- [ ] Confirmar que el Dockerfile/commit inspeccionado corresponde a la fuente efectiva de la imagen publicada.
- [ ] Revisar modos y requisitos de escritura del árbol OJS y definir una política de plugins inmutables.
- [ ] Implementar la corrección en el Dockerfile, construir una nueva imagen y validar en TEST antes de cualquier cambio en PROD.

**Alcance:** inspección y análisis del Dockerfile compartido. No se modificaron el repositorio Gitea, Dockerfile, imagen, contenedores, permisos, ACL, bases de datos ni servicios. No se ejecutó ninguna operación en PROD ni TEST.


### 5.14. Confirmación del Dockerfile efectivo y política mínima de escritura para OJS 3.5 (10-dic-2026)

#### Correspondencia del Dockerfile con la imagen publicada

El administrador repitió la comparación Git desde el directorio correcto del repositorio local:

- Directorio raíz: `/srv/encit/apps/revista/dev`.
- Rama: `deploy/ojs-material-2026-12-03`.
- HEAD: `ae3f15ba62678c66c7b9839f07ffe15c1cc39c53`.
- Comparación: `git diff 21ae67c0dbfaf318b012d88f3df514cc1769188c ae3f15ba62678c66c7b9839f07ffe15c1cc39c53 -- Dockerfile`.
- Resultado: salida vacía, sin diferencias.

Por tanto, el Dockerfile de la rama local es idéntico al Dockerfile del commit de aplicación publicado `21ae67c`, al menos en el archivo comparado. Esto resuelve la comprobación de correspondencia que quedó pendiente en la sección 5.13. Se conserva como evidencia adicional la verificación del TAR oficial por SHA-256 y sus propietarios numéricos UID/GID 1000.

#### Requisitos de escritura identificados en la documentación de PKP/OJS

La documentación oficial consultada establece los siguientes principios:

- El directorio privado `files_dir` almacena archivos editoriales y debe permanecer fuera del directorio público; la aplicación necesita acceso de lectura/escritura a ese directorio.
- `public/` almacena archivos que deben servirse públicamente y requiere escritura para las cargas públicas.
- `cache/` y sus subdirectorios de caché requieren escritura para las operaciones de caché de OJS.
- El archivo `config.inc.php` puede necesitar escritura durante la instalación automática, pero después de instalar OJS debe protegerse para que el proceso web no pueda modificar la configuración.
- La configuración oficial de OJS contempla `allow_plugin_install`, con opciones `on`, `gallery_only`, `upgrade_only` y `off`. El valor `off` deshabilita la instalación de plugins tanto por carga como por Plugin Gallery.
- La guía de plugins documenta la carga de plugins externos y las operaciones de actualización desde la interfaz administrativa. Esas operaciones modifican el árbol de código de plugins; no son un requisito de escritura para atender solicitudes normales de la aplicación.

Referencias oficiales:
- PKP, [Securing Your System — File Permissions](https://docs.pkp.sfu.ca/admin-guide/en/securing-your-system/).
- PKP, [OJS Configuration Template](https://github.com/pkp/ojs/blob/main/config.TEMPLATE.inc.php), sección `allow_plugin_install` y ajustes de caché/archivos.
- PKP, [OJS/OMP/OPS Plugin Guide and Inventory](https://docs.pkp.sfu.ca/plugin-inventory/en/).

#### Política mínima recomendada para la imagen

Se recomienda adoptar una política de código inmutable:

1. **Código de OJS y plugins:** propiedad `root:root`; Apache/PHP debe tener lectura y los permisos de ejecución que correspondan, pero no escritura. En la construcción de imagen se debe normalizar la propiedad y retirar escritura a grupo/otros sin destruir los bits de ejecución existentes. No se recomienda aplicar un `chmod` uniforme que reemplace todos los modos.
2. **Directorios operativos escribibles por `www-data`:**
   - `/var/www/html/cache`, incluidos sus subdirectorios.
   - `/var/www/html/public`, incluidos los subdirectorios que OJS cree para archivos públicos.
   - `/var/ojs-files` (o la ruta efectiva definida por `files_dir`), fuera del web root.
3. **Configuración:** `config.inc.php` debe ser legible por PHP, pero no escribible por el proceso web después de completar la instalación. La propiedad/grupo/modo concretos deben comprobarse contra el montaje real antes de modificarlos; esta actualización no cambia la configuración existente.
4. **Plugins:** fijar `allow_plugin_install = off` en la configuración de producción si se adopta el flujo de plugins versionados. Los plugins se incorporarían al Dockerfile/artefacto, con dependencias Composer resueltas durante el build cuando corresponda. Las tareas de instalación/actualización de versión que modifiquen la base de datos se ejecutarían separadamente, una sola vez por entorno y mediante un procedimiento controlado; nunca durante el build de la imagen.
5. **Validación:** antes de publicar una imagen corregida, verificar en TEST que `www-data` puede escribir en `cache`, `public` y `files_dir`, y que no puede escribir en `plugins` ni en el código de OJS. Ejecutar además pruebas funcionales de cargas públicas/privadas, caché, worker, scheduler y del plugin incorporado.

La alternativa de mantener `plugins/` escribible por Apache para conservar instalaciones desde la interfaz no es la recomendada: amplía la superficie de modificación del código de ejecución y contradice la política de imagen inmutable. `gallery_only` no resuelve ese riesgo, porque sigue permitiendo instalar desde la galería.

#### Límites y comprobaciones todavía necesarias

La documentación de PKP permite definir el mínimo general anterior, pero no sustituye la revisión del plugin PKP|PN 4.0.1-0 ni de otros plugins específicos. Antes de cerrar el Dockerfile deben identificarse posibles rutas de datos propias del plugin y comprobarse que no escribe dentro de su propio directorio de código. También debe inventariarse el árbol completo de OJS para confirmar si existe alguna ruta adicional que el runtime requiera modificar.

El ajuste de propiedad/modos, la opción `allow_plugin_install`, la incorporación de PKP|PN y cualquier migración siguen siendo propuestas. No se modificaron Dockerfile, repositorios Gitea, imagen, contenedores, permisos, ACL, `.env`, configuración OJS, base de datos ni servicios de TEST o PROD. No se instaló ni registró PKP|PN.

#### Estado

- [x] Confirmar que el Dockerfile de la rama local es idéntico al del commit publicado `21ae67c`.
- [x] Revisar en documentación oficial PKP las rutas generales de escritura de OJS y la opción `allow_plugin_install`.
- [x] Definir la política recomendada de código inmutable y directorios de datos escribibles.
- [ ] Inventariar rutas de escritura adicionales del árbol OJS y del plugin PKP|PN 4.0.1-0.
- [ ] Preparar y revisar el cambio mínimo del Dockerfile, preservando modos ejecutables.
- [ ] Construir una imagen nueva y validar permisos y flujos funcionales en TEST.
- [ ] Sólo después de validar TEST, evaluar y autorizar por separado cualquier cambio en PROD.

**Alcance:** análisis documental y comparación Git de sólo lectura. No se aplicaron cambios en ningún entorno.


### 5.15. Inventario focalizado de escritura del plugin PKP|PN 4.0.1-0 (10-dic-2026)

Se inspeccionó el código fuente del tag oficial `v4_0_1-0` del repositorio `pkp/pln`, release identificado para OJS 3.5. La inspección se concentró en el punto de entrada del plugin, tarea programada, generador de depósitos, formularios/configuración, migración, manifiesto Composer y README. No se hizo una auditoría exhaustiva de cada archivo del repositorio ni de las dependencias de Composer.

Archivos fuente consultados:
- `PlnPlugin.php`, blob `d2d1118fca356b205604e43d3a8cc9c96ed5bef5`.
- `classes/tasks/Depositor.php`, blob `ff2f261380b2e7d2a9d2b1a9f749d31022d64efe`.
- `classes/DepositPackage.php`, blob `046a8d4b2ef25ae69da305a1d6219eab65738236`.
- `classes/form/SettingsForm.php`, blob `0d72250dffe613c2175e2c5ab4d9da35de4be23e`.
- `classes/migration/install/SchemaMigration.php`, blob `5e8137dd89274dc6bc0c4930b4ef564aaca40559`.
- `composer.json`, blob `38ef1d5cd4d9537aafb732ddf877c9b1ab250725`.
- `version.xml`, blob `63beccb8daaa804c50d688b9a31c11f7d4d40c70`.

El `version.xml` declara versión `4.0.1.0`, fecha `2026-09-16` y compatibilidad de la serie 4.x con OJS 3.5. El `composer.json` requiere PHP `^8.2` y `whikloj/bagittools ^6.0`; la instalación manual debe ejecutar `composer install` en el directorio del plugin para producir `vendor/`. El README oficial indica instalar los archivos bajo `plugins/generic/pln` y ejecutar `php lib/pkp/tools/installPluginVersion.php plugins/generic/pln/version.xml` desde la raíz de OJS. Esa herramienta aplica la instalación/actualización de esquema y puede crear campos/tablas en la base de datos.

#### Rutas que el plugin utiliza durante la ejecución

**1. Código del plugin: `plugins/generic/pln/`**

El punto de entrada carga clases, plantillas, XML de configuración y `vendor/autoload.php`. En las clases revisadas no se identificó escritura de archivos dentro del directorio del plugin durante el depósito normal. El código, `version.xml`, plantillas y dependencias Composer deben estar presentes en la imagen y ser legibles por PHP; no necesitan ser escribibles por Apache.

**2. Depósitos: `files_dir/pln/`**

La tarea `Depositor` obtiene el directorio privado de archivos de cada revista mediante `ContextFileManager` y crea `pln/`. `DepositPackage` usa subdirectorios por UUID para generar:
- un documento Atom XML del depósito;
- el directorio temporal de trabajo BagIt;
- el paquete ZIP enviado al servidor de staging.

El código crea, actualiza y elimina esos archivos durante el ciclo de preservación. Por ello, el directorio privado configurado como `files_dir` debe ser escribible por el usuario que ejecuta la tarea y persistente entre recreaciones de contenedores.

**3. Bitácoras: `files_dir/scheduledTaskLogs/`**

El README oficial indica que la tarea genera archivos diarios `PKPPLNDepositorTask-*` dentro de `scheduledTaskLogs` bajo el directorio privado de archivos. El directorio debe ser escribible por el proceso que ejecuta el scheduler. Esta ruta forma parte de la persistencia de OJS, no del código del plugin.

**4. Temporales: `sys_get_temp_dir()`**

`DepositPackage::generatePackage()` crea archivos temporales para la exportación y los términos mediante `tempnam(sys_get_temp_dir(), ...)`, los consume durante la generación del BagIt y después los elimina. En la imagen actual se debe comprobar que el directorio temporal efectivo de PHP (habitualmente `/tmp`) sea escribible por el usuario que ejecuta worker/scheduler. Si en el futuro se activa `ReadonlyRootfs=true`, habrá que proporcionar un montaje temporal escribible explícito.

**5. Archivos editoriales de origen y código de OJS**

El plugin lee los archivos editoriales desde `files_dir` y consulta esquemas XML de los plugins nativos de importación/exportación y de `lib/pkp`. Estas rutas necesitan lectura, no escritura. La configuración del plugin (incluidos acuerdos y preferencias por revista) se almacena en la base de datos; la migración crea/actualiza las tablas `pln_deposits` y `pln_deposit_objects`. No se identificó una necesidad de escribir código o configuración PHP del plugin durante el procesamiento.

#### Implicaciones para los contenedores ENCiT

La ruta configurada en el despliegue es `/var/ojs-files` para el directorio privado. Si `files_dir` en el `config.inc.php` efectivo apunta a esa ruta, las rutas de trabajo del plugin quedarán dentro del volumen persistente existente:
- `/var/ojs-files/pln/`
- `/var/ojs-files/scheduledTaskLogs/`

El volumen debe estar disponible con escritura para el proceso que ejecuta la tarea. El plugin también requiere que `/tmp` sea escribible por ese proceso. No se propone crear volúmenes adicionales para `pln/`: deben residir dentro del directorio persistente `files_dir`.

La fuente oficial no justifica mantener `plugins/` escribible por Apache. La corrección de propiedad del código y la incorporación de `vendor/` en la imagen son compatibles con la operación del plugin. El comando `installPluginVersion.php` debe ejecutarse en un procedimiento de instalación/actualización controlado, con conectividad a MariaDB y acceso de lectura al código; no debe ejecutarse durante el build ni automáticamente al arrancar cada réplica. La tarea programada diaria es independiente de esa migración.

#### Propuesta mínima para el Dockerfile

Una vez confirmada la estructura real del Dockerfile y las rutas que ya normaliza, la corrección de propiedad puede aplicarse después del `COPY --from=build` y antes de terminar la imagen. El patrón a evaluar es:

```dockerfile
# El código de OJS y los plugins se distribuyen como contenido inmutable.
RUN chown -R root:root /var/www/html \
    && find /var/www/html -xdev -type d -exec chmod go-w {} + \
    && find /var/www/html -xdev -type f -exec chmod go-w {} + \
    # Restaurar escritura sólo en los directorios operativos.
    && chown -R www-data:www-data /var/www/html/cache /var/www/html/public /var/ojs-files
```

Este bloque es un patrón de revisión, no un parche listo para aplicar: antes de incorporarlo se deben comprobar las rutas existentes, enlaces simbólicos, modos especiales y el orden de las instrucciones actuales. `chmod go-w` conserva los bits de ejecución existentes y elimina escritura de grupo/otros; al ser el código propiedad de root, el usuario web no podrá modificarlo. Las instrucciones actuales que establecen los modos de los directorios operativos deben conservarse y ejecutarse después de la normalización, si así corresponde.

La configuración efectiva de PROD se reportó montada como sólo lectura. Se debe conservar esa protección. La recomendación `allow_plugin_install = off` debe evaluarse y aplicarse mediante el mecanismo de configuración versionado/administrado, no mediante una edición manual del `.env` ni del contenedor. Esta opción impide la instalación de plugins desde la interfaz y es coherente con el modelo de plugins incorporados a imágenes versionadas.

#### Validaciones pendientes antes de modificar el Dockerfile

- Confirmar en TEST el valor efectivo de `files_dir` y que resuelve a `/var/ojs-files`.
- Comprobar el usuario efectivo de los procesos web, worker y scheduler; verificar que cada uno puede escribir en `files_dir/pln`, `files_dir/scheduledTaskLogs` y el directorio temporal PHP.
- Confirmar que `cache`, `public` y `files_dir` siguen escribibles por los procesos correspondientes después del endurecimiento.
- Comprobar que `plugins/generic/pln` y el resto del código son legibles, pero no escribibles por `www-data`.
- Incorporar `vendor/` durante la construcción de la imagen con el lockfile del release, sin ejecutar migraciones en el build.
- Instalar/actualizar el plugin en TEST una sola vez con el comando oficial, después de respaldo de TEST; validar tablas, estado del plugin, tarea programada, logs, creación de paquete y transferencia sólo contra el entorno de pruebas autorizado.
- No aceptar términos ni registrar la revista en PKP PN sin aprobación editorial/institucional y sin cumplir los criterios de elegibilidad (ISSN y al menos un artículo publicado).
- No ejecutar ningún cambio en PROD como parte de estas validaciones.

**Alcance:** lectura focalizada del código oficial PKP|PN 4.0.1-0 y diseño de una propuesta. No se modificaron repositorios Gitea, Dockerfile, imagen, contenedores, permisos, ACL, configuración, base de datos ni servicios TEST/PROD. No se instaló ni habilitó el plugin.

### 5.16. Confirmación de la arquitectura de tareas programadas en TEST (10-dic-2026)

El administrador confirmó expresamente que **TEST no tiene instalados ni declarados los servicios `worker` y `scheduler`**. Esta es una diferencia intencional respecto de PROD, donde ambos servicios sí forman parte del despliegue. No debe tratarse como una omisión pendiente de corregir en TEST sin una decisión operativa expresa.

#### Evidencia de sólo lectura compartida por el administrador

- `docker compose ps --services` devolvió únicamente `db` y `web`.
- `docker compose ps` mostró los contenedores `encit-revista-test-db-1` y `encit-revista-test-web-1` activos; no hay contenedores TEST de worker ni scheduler.
- La inspección del contenedor web no encontró los ejecutables `cron` ni `crond`.
- No se encontraron referencias a `scheduler.php` en las ubicaciones de cron inspeccionadas dentro del contenedor.
- En el host `pruebas`, la búsqueda de referencias a `scheduler.php` en `/etc/crontab`, `/etc/cron.d` y `/var/spool/cron/crontabs` no devolvió coincidencias.
- La consulta de timers systemd del host no mostró timers relacionados con OJS, Revista, scheduler o ENCiT.
- La configuración Compose efectiva de TEST volvió a declarar únicamente `db` y `web`.

#### Consecuencias para la validación de PKP|PN

La inspección focalizada del código PKP|PN 4.0.1-0 (sección 5.15) identificó que la tarea de depósito necesita escribir bajo `files_dir/pln/` y `files_dir/scheduledTaskLogs/`, además de utilizar el directorio temporal PHP. En TEST se confirmó que `files_dir = /var/ojs-files`, que `www-data` puede escribir en `/var/ojs-files` y `/tmp`, y que no puede escribir en `/var/www/html/plugins` ni en `/var/www/html/plugins/generic`. Los subdirectorios `pln` y `scheduledTaskLogs` todavía no existían durante la inspección; no se crearon como parte de estas comprobaciones.

La arquitectura actual de TEST permite analizar permisos y preparar la incorporación versionada del plugin, pero **no proporciona un ejecutor programado permanente**. Por tanto, no se puede afirmar que la tarea de depósito se ejecute automáticamente en TEST ni considerar validada su operación programada. Una prueba manual controlada del comando scheduler, si se decide realizar, sería distinta de disponer de un servicio scheduler permanente y requeriría definir previamente el alcance y evitar depósitos hacia PKP PN.

No se propone instalar cron dentro del contenedor web ni añadir automáticamente servicios worker/scheduler a TEST. Cualquier cambio de arquitectura deberá diseñarse y autorizarse por separado, considerando que PROD sí dispone de esos servicios y que sus identidades, montajes y permisos deben verificarse para las rutas de trabajo del plugin.

#### Estado

- [x] Confirmar que Compose TEST declara sólo `db` y `web`.
- [x] Confirmar que no hay cron/crond ni referencias locales a `scheduler.php` en el contenedor web inspeccionado.
- [x] Confirmar que no se encontraron cron del host ni timers systemd relacionados con OJS/Revista.
- [x] Registrar que la ausencia de worker/scheduler en TEST es intencional, según confirmación del administrador.
- [ ] Definir, si se requiere validar tareas programadas en TEST, un procedimiento de ejecución controlada que no registre la revista ni envíe depósitos a PKP PN.
- [ ] Verificar por separado las identidades y permisos efectivos de worker/scheduler en PROD para las rutas de datos del plugin, antes de habilitarlo allí.

**Alcance:** se documentaron resultados de inspecciones de sólo lectura y la aclaración expresa del administrador. No se modificaron Compose, cron, timers, servicios, contenedores, imágenes, Dockerfile, permisos, configuración OJS ni bases de datos de TEST o PROD. No se instaló ni activó PKP|PN.

### 5.17. Identidades de ejecución y montajes de worker/scheduler en PROD (10-dic-2026)

El administrador compartió resultados de inspección de sólo lectura de los contenedores PROD `web`, `worker` y `scheduler`, para determinar si las rutas requeridas por PKP|PN 4.0.1-0 están disponibles y bajo qué identidad se ejecutan los procesos.

#### Estado de contenedores e imagen

Los tres contenedores estaban activos al momento de la inspección:

- `encit-revista-prod-web-1`: Up 7 days.
- `encit-revista-prod-worker-1`: Up 53 minutes.
- `encit-revista-prod-scheduler-1`: Up 7 days.

El formato abreviado de la imagen mostrado por Docker fue `f023a639a7aa`, correspondiente al digest de imagen registrado previamente para OJS PROD:

`git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`

#### Montajes compartidos

Los tres contenedores reportaron exactamente los mismos montajes:

| Origen en host | Destino en contenedor | Modo |
|---|---|---|
| `/srv/encit/data/revista/prod/config/config.inc.php` | `/var/www/html/config.inc.php` | Sólo lectura |
| `/data/encit/data/revista/prod/files` | `/var/ojs-files` | Lectura/escritura |
| `/data/encit/data/revista/prod/public` | `/var/www/html/public` | Lectura/escritura |
| `/srv/encit/data/revista/prod/cache` | `/var/www/html/cache` | Lectura/escritura |

Esto confirma que web, worker y scheduler comparten el mismo volumen persistente de archivos y la misma configuración protegida como sólo lectura. No se requieren volúmenes distintos para las rutas de trabajo de PKP|PN.

#### Identidades reales de los procesos

La salida de procesos mostró:

- **web:** PID 1 Apache maestro como `root`; procesos trabajadores Apache como `www-data`, UID/GID `33:33`.
- **worker:** PID 1 ejecuta `php lib/pkp/tools/jobs.php work --sleep=3 --max-time=3600 --memory=256` como `root`.
- **scheduler:** PID 1 ejecuta un bucle de shell como `root`, que invoca `php lib/pkp/tools/scheduler.php run` y espera 60 segundos entre iteraciones.

La cuenta `www-data` existe en los tres contenedores con UID/GID `33:33`, pero su existencia no implica que worker o scheduler la utilicen. La evidencia de procesos indica que ambos ejecutores operan actualmente como UID 0.

**Implicación de seguridad:** worker y scheduler tienen privilegios de root dentro de sus respectivos contenedores. Esto excede los privilegios necesarios para escribir en los volúmenes de datos y ejecutar PHP sobre código de la aplicación. No se cambia esa configuración en esta actualización; debe evaluarse como un endurecimiento separado, revisando previamente entrypoint, permisos de archivos, tareas, señales y compatibilidad del contenedor.

#### Rutas de PKP|PN y pruebas de escritura

En los tres contenedores, la configuración reportó `files_dir = /var/ojs-files`. Los metadatos observados fueron:

| Ruta | Propietario:grupo | Modo | Resultado |
|---|---:|---:|---|
| `/var/ojs-files` | 33:33 | 750 | Existe |
| `/var/ojs-files/pln` | — | — | No existe |
| `/var/ojs-files/scheduledTaskLogs` | 33:33 | 755 | Existe |
| `/tmp` | 0:0 | 1777 | Existe |
| `/var/www/html/plugins/generic/pln` | — | — | No existe |

La prueba de escritura ejecutada explícitamente como `www-data` produjo el mismo resultado en los tres contenedores:

- `/var/ojs-files`: escribible.
- `/var/ojs-files/scheduledTaskLogs`: escribible.
- `/tmp`: escribible.
- `/var/ojs-files/pln`: no existe; no se intentó crear.
- `/var/www/html/plugins/generic/pln`: no existe porque PKP|PN aún no está incorporado a la imagen.

La prueba de escritura como `www-data` no es una prueba de la identidad efectiva del worker o scheduler: ambos procesos principales son root. Por ello, no debe interpretarse como una demostración de que esos servicios estén ejecutándose con privilegios mínimos. Root puede acceder a las rutas, pero el objetivo de diseño debe ser que las tareas de OJS funcionen con una identidad no privilegiada y con escritura limitada a los directorios operativos.

#### Diagnóstico y decisiones pendientes

1. La topología de montajes es consistente: los tres servicios comparten `files_dir`, `public`, `cache` y la configuración de sólo lectura.
2. Los directorios persistentes actuales permiten escritura a `www-data` en las rutas ya existentes necesarias para archivos y logs. El directorio específico `files_dir/pln/` aún no existe; no se creó durante la inspección.
3. El código PKP|PN no está instalado en ninguno de los contenedores inspeccionados.
4. Worker y scheduler ejecutan sus procesos principales como root. Antes de habilitar PKP|PN conviene revisar y, si es compatible, diseñar una ejecución con UID/GID `33:33`, conservando los permisos de lectura del código y escritura sólo en los volúmenes de datos, caché, público y temporales.
5. No se debe cambiar ahora el usuario de ejecución, crear directorios, modificar permisos, reconstruir la imagen ni reiniciar servicios. Cualquier endurecimiento debe probarse primero con una imagen y despliegue controlados en el entorno que corresponda; TEST no tiene worker ni scheduler por decisión expresa del administrador (sección 5.16).

#### Estado

- [x] Confirmar que los tres contenedores PROD están activos.
- [x] Confirmar que los tres comparten los mismos montajes y que `config.inc.php` es de sólo lectura.
- [x] Identificar Apache workers como `www-data` y los procesos principales worker/scheduler como `root`.
- [x] Confirmar `files_dir = /var/ojs-files` en los tres contenedores.
- [x] Comprobar que `www-data` puede escribir en `/var/ojs-files`, `scheduledTaskLogs` y `/tmp`.
- [x] Registrar que `files_dir/pln` y el directorio de código del plugin todavía no existen.
- [ ] Revisar el Dockerfile, entrypoint y Compose efectivos para determinar por qué worker/scheduler arrancan como root y si admiten ejecución segura como UID/GID 33:33.
- [ ] Diseñar y validar por separado el endurecimiento de worker/scheduler, sin afectar la operación actual.
- [ ] Incorporar PKP|PN a una imagen inmutable y validar en un entorno de pruebas autorizado antes de cualquier promoción.

**Alcance:** se documentaron las salidas de inspección compartidas por el administrador. No se ejecutaron comandos adicionales en PROD ni se modificaron Dockerfile, Compose, imágenes, contenedores, usuarios, permisos, montajes, archivos, configuración OJS, bases de datos o servicios. No se instaló ni activó PKP|PN y no se ejecutó manualmente el scheduler.

### 5.18. Viabilidad preliminar de ejecutar worker/scheduler como www-data en PROD (10-dic-2026)

Se completó la inspección de sólo lectura del usuario predeterminado de la imagen, el entrypoint, la legibilidad del código OJS y las rutas de escritura requeridas por PHP CLI. El objetivo fue evaluar si los servicios `worker` y `scheduler` pueden dejar de ejecutarse como root.

#### Imagen y arranque

La imagen usada por PROD no define un usuario predeterminado: el metadato `Config.User` es `None`. Por tanto, Docker ejecuta como root los comandos de los servicios que no declaran `user`.

La configuración efectiva de Compose no declara `user`, `entrypoint` ni una sustitución de entrypoint para `web`, `worker` o `scheduler`. Los comandos específicos de worker y scheduler sustituyen el comando predeterminado de Apache, pero no cambian la identidad del proceso.

El entrypoint de la imagen, `/usr/local/bin/docker-php-entrypoint`, contiene únicamente la lógica estándar para ajustar argumentos que comienzan con guion y, después, ejecuta `exec "$@"`. No realiza inicializaciones ni cambios de propiedad que requieran privilegios de root.

#### Código y configuración legibles

En ambos contenedores, ejecutando las comprobaciones como `www-data` (UID/GID `33:33`), se confirmó lectura de:

- `/var/www/html/config.inc.php`
- `/var/www/html/lib/pkp/tools/jobs.php`
- `/var/www/html/lib/pkp/tools/scheduler.php`

Los scripts PHP pertenecen a UID/GID `1000:1000` y tienen modo `664`; el directorio `/var/www/html/lib` pertenece a `1000:1000` y tiene modo `775`. A pesar de esa propiedad, la prueba de lectura como `www-data` fue satisfactoria. No se requiere que el ejecutor sea propietario del código para leer y ejecutar esos scripts PHP.

#### PHP CLI y escritura operativa

En ambos contenedores, PHP CLI reportó versión `8.3.37`, SAPI `cli` y directorio temporal `/tmp`. No se configuraron valores explícitos para `upload_tmp_dir`, `session.save_path` ni `error_log`; PHP mostró sus valores predeterminados.

Las pruebas realizadas como `www-data` dieron los siguientes resultados tanto en worker como en scheduler:

| Ruta | Lectura/escritura comprobada |
|---|---|
| `/var/www/html/config.inc.php` | Lectura |
| `/var/www/html/lib/pkp/tools/jobs.php` | Lectura |
| `/var/www/html/lib/pkp/tools/scheduler.php` | Lectura |
| `/var/ojs-files` | Escritura |
| `/var/ojs-files/scheduledTaskLogs` | Escritura |
| `/var/www/html/cache` | Escritura |
| `/var/www/html/public` | Escritura |
| `/tmp` | Escritura |

La prueba confirmó además que `www-data` puede crear entradas bajo `/var/ojs-files`, por lo que el directorio `/var/ojs-files/pln` podrá crearse cuando corresponda. No se creó durante esta inspección.

#### Evaluación

Con la evidencia disponible, no se identificó una dependencia del entrypoint, de la lectura del código, de la configuración PHP CLI o de las rutas operativas inspeccionadas que obligue a ejecutar worker y scheduler como root. Por ello, **es viable preparar y probar una configuración con `user: "33:33"` en ambos servicios**, manteniendo intactos sus comandos, montajes y política de reinicio.

Esta conclusión es una evaluación de viabilidad, no una validación funcional completa: no se arrancaron procesos bajo UID/GID 33:33, no se ejecutaron trabajos de cola ni tareas programadas con esa identidad y no se inspeccionaron todas las posibles escrituras indirectas de extensiones o tareas futuras. La modificación debe probarse primero en un entorno controlado, con supervisión de logs y verificación de persistencia, antes de considerar cualquier promoción a PROD.

El servicio `web` debe conservar su arranque actual: Apache inicia como root y crea sus procesos trabajadores como `www-data`. No se propone aplicar `user: "33:33"` al servicio web.

#### Estado y alcance

- [x] Confirmar que la imagen no declara usuario predeterminado.
- [x] Confirmar que el entrypoint sólo ejecuta el comando recibido y no requiere inicialización privilegiada.
- [x] Confirmar que `www-data` puede leer configuración y scripts PHP de worker/scheduler.
- [x] Confirmar PHP CLI 8.3.37 y `sys_get_temp_dir() = /tmp`.
- [x] Confirmar escritura como `www-data` en archivos, logs, caché, público y temporales, en ambos contenedores.
- [x] Confirmar que el directorio padre permite crear `/var/ojs-files/pln`, sin crearlo.
- [ ] Preparar una modificación controlada de Compose que establezca `user: "33:33"` sólo en worker y scheduler.
- [ ] Validar la modificación con ejecución real de ambos servicios bajo UID/GID 33:33 en un entorno de pruebas autorizado.
- [ ] Revisar logs, tareas, señales, permisos y persistencia antes de considerar la promoción a PROD.

**Alcance:** se documentaron los resultados de las inspecciones de sólo lectura compartidas por el administrador. No se modificaron Compose, Dockerfile, imagen, contenedores, usuarios, permisos, archivos, configuración, bases de datos ni servicios. No se ejecutaron trabajos ni tareas programadas y no se instaló ni activó PKP|PN.


### 5.19. Preparación del cambio de identidad para worker/scheduler (10-dic-2026)

A partir de la evaluación preliminar de la sección 5.18, se preparó un cambio mínimo en el Compose de producción versionado en el repositorio Gitea `encit/encit-infrastructure`, rama `main`.

#### Cambio observado en el árbol de trabajo

El administrador compartió el diff de:

```text
repos/revista/deploy/production/docker-compose.yml
```

El archivo agrega exclusivamente:

```yaml
worker:
  user: "33:33"
```

y:

```yaml
scheduler:
  user: "33:33"
```

La inspección previa reportó como base del repositorio el commit `68bb81f20c5165ed6d2123539d7a9f7e9a4f7c71`, rama `main`, con el árbol de trabajo inicialmente limpio. El diff compartido muestra las dos adiciones y no muestra cambios a los comandos, montajes, dependencias, redes o políticas de reinicio. El servicio `web` permanece sin cambios.

**Estado de versionado:** el cambio fue observado en el árbol de trabajo local de Gitea como modificación no confirmada. No se ha reportado commit ni push de este cambio a Gitea; por tanto, no debe describirse como incorporado todavía a la rama remota ni como configuración efectiva de PROD.

#### Validación y límites

La modificación corresponde a la propuesta de ejecutar worker y scheduler con UID/GID `33:33` (`www-data`). La evidencia de la sección 5.18 sustenta su viabilidad preliminar: lectura de configuración y scripts PHP, y escritura en los directorios operativos inspeccionados. Sin embargo, todavía no demuestra el arranque ni el funcionamiento real de ambos servicios con esa identidad.

Antes de considerar la promoción del cambio se requiere:

- [ ] Validar la sintaxis y configuración resultante de Compose.
- [ ] Probar el arranque de worker y scheduler como UID/GID `33:33` en un entorno aislado, sin conexión a la base de datos PROD ni ejecución de trabajos editoriales o depósitos.
- [ ] Revisar logs, señales, tareas y posibles rutas adicionales de escritura.
- [ ] Confirmar que la configuración versionada en Gitea se confirma y publica sólo después de revisar el resultado de las pruebas.
- [ ] Evaluar por separado cualquier despliegue en PROD y obtener autorización explícita antes de ejecutarlo.

TEST conserva deliberadamente sólo los servicios `db` y `web`; no se propone añadirle worker ni scheduler de forma permanente para esta validación.

**Alcance:** se documentó el diff compartido por el administrador y su estado no confirmado en el árbol de trabajo local de Gitea. No se hizo commit ni push a Gitea, no se modificó el servidor PROD o TEST, y no se reconstruyeron imágenes, reiniciaron contenedores, ejecutaron tareas ni cambiaron permisos. El cambio permanece pendiente de validación aislada y de autorización independiente para cualquier despliegue productivo.


### 5.20. Prueba aislada básica de worker/scheduler con UID/GID 33:33 (10-dic-2026)

Se ejecutó una prueba desechable con la imagen exacta:

`git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`

La inspección confirmó que la imagen no define `Config.User`; Docker utiliza root por defecto cuando no se especifica un usuario. También se confirmó el entrypoint `docker-php-entrypoint`, el comando predeterminado `apache2-foreground` y el directorio de trabajo `/var/www/html`.

La prueba se ejecutó con `docker run --rm`, `--network none`, `--user 33:33` y directorios `tmpfs` desechables para `/var/ojs-files`, `/var/www/html/cache` y `/var/www/html/public`. No se montaron archivos del host, configuración de OJS ni datos persistentes, y no hubo conexión a bases de datos.

#### Resultados

- [x] Identidad efectiva: `uid=33(www-data) gid=33(www-data)`.
- [x] Lectura de `lib/pkp/tools/jobs.php` y `lib/pkp/tools/scheduler.php`.
- [x] PHP CLI 8.3.37.
- [x] Extensiones ZIP y CURL disponibles.
- [x] Escritura como UID/GID 33 en `/var/ojs-files`, `/var/ojs-files/pln`, `/var/ojs-files/scheduledTaskLogs`, `/var/www/html/cache`, `/var/www/html/public` y `/tmp`.
- [x] Resultado final reportado: `PRUEBA BÁSICA CORRECTA`.

En una primera ejecución exploratoria se comprobó también la lectura de los dos scripts. Un chequeo adicional de `/var/www/html/config.TEMPLATE.inc.php` falló porque esa ruta no está presente en la imagen; se retiró ese archivo de la lista de requisitos y la prueba completa posterior terminó correctamente. Este resultado no afecta la lectura de los scripts de worker y scheduler.

#### Alcance y pendientes

La prueba acredita identidad, lectura de scripts y escritura básica en rutas operativas desechables. **No acredita el arranque funcional de worker ni scheduler, ni la ejecución correcta de trabajos de cola o tareas programadas.** No se invocaron `jobs.php` ni `scheduler.php`; no se ejecutaron tareas editoriales ni depósitos.

- [x] Prueba básica aislada de identidad, lectura y escritura.
- [ ] Validar la sintaxis y configuración resultante del Compose versionado.
- [ ] Diseñar y ejecutar una validación funcional con base de datos y configuración exclusivamente desechables, sin conectividad con PROD y sin trabajos editoriales reales.
- [ ] Revisar logs, señales, tareas y posibles rutas adicionales de escritura.
- [ ] Confirmar el commit/push de la modificación en Gitea después de revisar el diff y las pruebas.
- [ ] Evaluar por separado cualquier despliegue en PROD y obtener autorización explícita antes de ejecutarlo.

TEST conserva deliberadamente sólo `db` y `web`; esta prueba no añadió worker ni scheduler a TEST. No se modificaron servicios, contenedores, permisos, imágenes, archivos ni datos en PROD o TEST.

**Conclusión:** la prueba básica no detectó incompatibilidades de identidad, lectura o escritura con UID/GID 33:33 en las rutas evaluadas. El cambio sigue siendo una propuesta pendiente de validación funcional; no se considera aprobado para producción.


### 5.21. Inspección del material de despliegue y preparación de la prueba funcional aislada (11-dic-2026)

Se revisaron los archivos compartidos del repositorio local `encit-infrastructure`, así como la imagen OJS disponible en el host de pruebas. Esta revisión se realizó para diseñar una prueba funcional de worker y scheduler con UID/GID `33:33`, sin reutilizar recursos de PROD o TEST.

#### Estado del repositorio Gitea

El administrador reportó la rama `main`, HEAD `68bb81f20c5165ed6d2123539d7a9f7e9a4f7c71` y el archivo `repos/revista/deploy/production/docker-compose.yml` modificado pero sin confirmar (`M`). El contenido compartido conserva `user: "33:33"` únicamente en `worker` y `scheduler`; `web` no tiene ese ajuste. No se reportó commit ni push. Esta modificación sigue siendo local y no debe considerarse desplegada ni efectiva en PROD.

#### Compose y material TEST

El Compose TEST compartido declara `db`, `web`, `worker` y `scheduler`; los cuatro servicios comparten los volúmenes de configuración, archivos, public y cache, y se conectan a una red externa `encit_control_edge`. Sin embargo, las inspecciones previas del entorno TEST en ejecución reportaron únicamente los servicios `db` y `web`. Por tanto, el archivo versionado no se toma como prueba de que worker y scheduler estén activos en el entorno TEST real ni se propone añadirlos allí de forma permanente.

Se detectó una diferencia que debe resolverse al preparar cualquier Compose temporal: el Compose TEST compartido monta `OJS_FILES_DIR` en `/var/www/ojs-files`, mientras que la configuración y las inspecciones de PROD usan `/var/ojs-files` como `files_dir`. La prueba aislada debe usar una única ruta coherente con la configuración temporal y validar explícitamente el montaje.

#### Generación de configuración e imagen

El script `repos/revista/scripts/generate-config.sh` genera `config.inc.php` desde el template de la imagen, pero está diseñado para un entorno desplegado: carga un archivo `.env`, crea directorios y obtiene el template desde `${REGISTRY}/encit/ojs:${IMAGE_TAG}`. No se ejecutó porque no corresponde directamente a la referencia inmutable de la imagen probada ni a un entorno efímero. Se usará sólo como referencia para preparar una configuración temporal independiente.

La inspección de la imagen exacta `git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13` reportó:

- `/var/www/html/config.TEMPLATE.inc.php` existe (modo `0640`, UID/GID `0:0`).
- `/var/www/html/config.inc.php` no existe en la imagen, como se espera cuando se suministra mediante un montaje externo.
- `tools/install.php`, `lib/pkp/tools/jobs.php` y `lib/pkp/tools/scheduler.php` existen.
- No existe `/var/www/html/lib/pkp/tools/install.php`; la herramienta de instalación identificada es `/var/www/html/tools/install.php`.

#### Instalador CLI

La ejecución exploratoria de `php tools/install.php --help` terminó con una excepción al no encontrar `config.inc.php`. La lectura del código confirmó que `tools/install.php` carga primero el bootstrap de OJS y luego ejecuta un instalador interactivo que solicita parámetros por entrada estándar; no es una utilidad de ayuda autónoma. Por ello, no se volverá a invocar sin antes suministrar una configuración válida y una base de datos desechable.

El template contiene las claves relevantes para configurar la instancia aislada: `app_key`, `installed`, `base_url`, `allowed_hosts`, `sandbox`, `driver`, `host`, `username`, `password`, `name` y `files_dir`. La configuración temporal sólo deberá marcar `installed = On` después de que la base desechable tenga el esquema OJS correctamente instalado.

#### Diseño y límites de la siguiente prueba

La validación funcional se diseñará con proyecto Compose, red interna, MariaDB, configuración y directorios desechables exclusivos. No publicará puertos, no montará archivos ni volúmenes de PROD/TEST, no se conectará a redes externas existentes y no usará credenciales institucionales. La prueba debe comprobar por separado el arranque de worker y scheduler como UID/GID `33:33`, la conexión a la base OJS de prueba, el comportamiento de logs/señales y las rutas de escritura.

La mera conexión a una base vacía sin esquema OJS no se considerará validación funcional. Tampoco se permitirá que scheduler procese tareas editoriales reales ni que worker consuma trabajos reales. La prueba debe usar una instalación nueva desechable y verificar qué tareas/trabajos existen antes de dejar los procesos en ejecución.

**Alcance:** se documentaron las salidas y archivos compartidos por el administrador. No se ejecutó el instalador OJS, no se creó ni inició un Compose temporal, no se modificaron contenedores, redes, volúmenes, archivos o bases de datos de PROD/TEST, y no se cambió el estado del repositorio Gitea. La validación funcional permanece pendiente.


### 5.22. Inspección del instalador CLI para preparar la instancia OJS desechable (11-dic-2026)

El administrador compartió la inspección de la imagen OJS fijada por digest, realizada en el host `pruebas`. Se revisó el instalador CLI, la clase de instalación, las claves relevantes de la plantilla y el inventario de contenedores en ejecución.

#### Comportamiento del instalador

Se confirmó que la herramienta de instalación es `/var/www/html/tools/install.php`. El archivo carga el bootstrap de OJS y ejecuta `PKP\\cliTool\\InstallTool`; no implementa una opción de ayuda autónoma. La clase `InstallTool` solicita los parámetros por `STDIN`, entre ellos:

- Idioma principal y locales adicionales.
- Directorio de archivos.
- Nombre de usuario, contraseña (dos veces) y correo del administrador OJS.
- Motor, host, usuario, contraseña y nombre de la base de datos.
- Identificador del repositorio OAI.
- Activación opcional del beacon.
- Confirmación final para instalar la aplicación.

La implementación OJS `APP\\install\\Install` hereda de `PKPInstall`. El comentario de la clase indica que la instalación crea las tablas y los datos iniciales de la base de datos y actualiza el archivo de configuración con los parámetros de instalación. Por ello, el instalador puede utilizarse para crear una instancia OJS completa sobre una MariaDB exclusivamente desechable.

La ejecución previa de `php tools/install.php --help` no constituye una prueba de instalación: el bootstrap falló al no encontrar `config.inc.php`. No se volvió a ejecutar el instalador en esta inspección.

#### Plantilla e inventario del host

La plantilla contiene, entre otras, las claves `app_key`, `installed`, `base_url`, `allowed_hosts`, `sandbox`, `driver`, `host`, `username`, `password`, `name` y `files_dir`. Los valores observados incluyen `installed = Off`, `driver = mysqli`, `host = localhost`, usuario/base de datos de ejemplo `ojs` y `files_dir = files`. La plantilla reporta zona horaria `UTC` y charset de conexión `utf8`.

Estos valores son únicamente valores iniciales del template; no deben reutilizarse sin adaptar host, credenciales, nombre de base y directorio de archivos al Compose temporal. La configuración de prueba deberá apuntar al servicio MariaDB por su nombre DNS dentro de la red privada de ese proyecto y a un directorio de archivos exclusivo.

El inventario compartido del host mostró los contenedores TEST `encit-revista-test-web-1` y `encit-revista-test-db-1`, además de los contenedores de la plataforma de control. No apareció ningún contenedor del proyecto aislado. Esto confirma que la inspección no creó ni inició la instancia temporal.

#### Decisión para la siguiente etapa

La prueba funcional puede avanzar mediante un Compose desechable con MariaDB nueva, red bridge interna, configuración y directorios propios. Se suministrarán de forma controlada las respuestas al instalador CLI para completar el esquema OJS. Antes de iniciar worker o scheduler se inspeccionarán las tareas y trabajos presentes en esa instancia nueva, para no ejecutar operaciones editoriales ni depósitos externos.

Se mantiene el criterio de no publicar puertos, no usar redes externas, no montar datos ni configuración de PROD/TEST y no usar credenciales institucionales. Los procesos worker y scheduler se probarán como UID/GID `33:33`; la prueba debe observar arranque, conexión a la base instalada, logs, señales y escritura en las rutas operativas.

**Alcance:** se documentó la salida de inspección compartida por el administrador. No se ejecutó el instalador, no se creó ni inició un Compose aislado, no se invocaron `jobs.php` ni `scheduler.php`, y no se modificaron recursos de PROD o TEST. La prueba funcional sigue pendiente.


### 5.23. Inspección de PKPInstall, worker de jobs y scheduler (11-dic-2026)

El administrador compartió la lectura de las implementaciones PHP de la imagen OJS fijada por digest. La revisión permite precisar los requisitos del instalador y distinguir las operaciones de consulta de las que ejecutan trabajos o tareas.

#### Requisitos y efectos del instalador

`PKPInstall::preInstall()` toma los parámetros del formulario CLI y configura la conexión Laravel a la base de datos con el motor, host, puerto, nombre, usuario y contraseña proporcionados. También registra el locale principal y los adicionales, y puede inicializar la zona horaria de la conexión.

Antes de instalar, `createDirectories()` exige que existan y sean escribibles tanto el directorio `files_dir` como `public_files_dir`. En el primero crea `site` y `usageStats`; en el segundo crea `site`. Por tanto, ambos directorios deben montarse y tener permisos adecuados para el usuario que ejecute el instalador. No basta con proporcionar una ruta inexistente.

`createConfig()` escribe, entre otros, `app_key`, `installed=On`, `base_url`, `allowed_hosts`, configuración de base de datos, locale, charset, `files_dir` e identificador OAI. `createData()` crea el usuario administrador inicial y su grupo de administración. La instalación debe ejecutarse una sola vez contra la base desechable nueva y con rutas exclusivas de la prueba.

#### Worker de trabajos

`tools/jobs.php` distingue operaciones de consulta y de mutación/ejecución. `list` y `total` consultan la cola; `work` inicia el worker persistente; `run` procesa trabajos en cola; `test` despacha trabajos de prueba; `purge`, `failed --clear`, `failed --redispatch` y `restart` modifican el estado de trabajos o la señal de reinicio.

El método `work()` comprueba que la aplicación no esté en mantenimiento ni en modo sandbox. Si se pasa `--test`, utiliza la cola de pruebas en lugar de la cola ordinaria. En otro caso usa la conexión y cola predeterminadas. El worker permanece como daemon y procesa trabajos según su configuración. La futura prueba debe limitarse a la cola de pruebas de la base recién instalada y utilizar un trabajo sintético exitoso; no debe consumir la cola normal ni ejecutar operaciones de limpieza/reenvío.

#### Scheduler

`tools/scheduler.php` ofrece operaciones diferentes:
- `list` enumera los eventos programados, su expresión cron, zona horaria y próxima ejecución; no invoca los eventos.
- `run` ejecuta las tareas que estén vencidas.
- `work` inicia un daemon que comprueba el reloj y lanza `run` al inicio de cada minuto.
- `test` permite ejecutar una tarea seleccionada.

El scheduler también comprueba las condiciones de mantenimiento y sandbox antes de procesar tareas. Debido a que `work` invoca periódicamente `run`, iniciar ese daemon sin conocer primero la lista de eventos podría ejecutar tareas programadas. La primera comprobación funcional será únicamente `scheduler.php list`; no se ejecutarán `run`, `test` ni `work` hasta revisar y aprobar explícitamente la lista de eventos para la instancia aislada.

#### Procedimiento ajustado

1. Crear el proyecto Compose aislado con MariaDB nueva, red interna, config y directorios de archivos/public exclusivos.
2. Garantizar que `files_dir` y `public_files_dir` existan y sean escribibles por el UID/GID de la prueba.
3. Ejecutar el instalador CLI una vez, con parámetros temporales y sin beacon.
4. Consultar la cola de jobs y el total; confirmar que la cola ordinaria y la de fallidos estén vacías.
5. Consultar `scheduler list` y revisar los eventos, sin dispararlos.
6. Probar el worker con un job sintético en la cola de pruebas y límites de ejecución; verificar identidad `33:33`, procesamiento correcto, logs y salida.
7. Mantener pendiente la prueba del daemon scheduler hasta que la lista de eventos demuestre que no habrá efectos externos ni editoriales. En su caso, realizar una prueba acotada y detenerla expresamente.

**Alcance:** la revisión se basó en la lectura de código compartida por el administrador. No se ejecutaron instalador, jobs ni scheduler; no se creó Compose temporal ni se modificó PROD o TEST. La validación funcional de ambos procesos permanece pendiente.


### 5.24. Verificación de la identidad de instalación y parámetros del formulario OJS (11-dic-2026)

Se continuó preparando una instancia OJS desechable en el host `pruebas` para validar worker y scheduler con UID/GID `33:33`. El administrador confirmó que el inventario inicial no mostró contenedores, volúmenes ni redes con el prefijo reservado `encit-ojs-uid33-`; por tanto, en esa inspección no existían recursos previos con ese nombre.

#### Imágenes y permisos de la plantilla

La imagen OJS se encontró localmente con el digest esperado:

`git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`

La primera referencia de MariaDB utilizada en el comando de inspección estaba truncada y Docker devolvió `invalid checksum digest length`. La inspección posterior de imágenes locales confirmó que `mariadb:11.8.9` está disponible con el digest completo:

`sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`

La imagen MariaDB declara el entrypoint `docker-entrypoint.sh` y el comando `mariadbd`; no define un usuario explícito en `Config.User`.

La prueba de lectura de `config.TEMPLATE.inc.php` como UID/GID `33:33` devolvió `Permission denied`. La inspección de sólo lectura como root precisó que el archivo pertenece a `root:root` y tiene modo `0640`. Esto explica el resultado: la plantilla no es legible por `www-data` en la imagen. La preparación de la instancia debe proporcionar una copia temporal legible y escribible por `33:33`, sin cambiar permisos de la imagen original ni de los entornos TEST/PROD.

#### Parámetros de configuración observados

La plantilla muestra, entre otros, `installed = Off`, `driver = mysqli`, `host = localhost`, valores de ejemplo `ojs` para usuario/contraseña/base de datos, `files_dir = files`, `public_files_dir = public`, charset `utf8` y `allowed_hosts = ''`. Son valores de plantilla y no deben reutilizarse como credenciales ni rutas finales de la prueba. La configuración temporal deberá apuntar al nombre DNS del servicio MariaDB dentro de la red privada del Compose y usar directorios exclusivos.

#### Formulario de instalación

La salida compartida contiene la implementación de `PKP\\install\\form\\InstallForm`. Confirma que el formulario web utiliza `UTC` como zona horaria inicial, obtiene el locale predeterminado del entorno, propone `mysqli` como controlador, `localhost` como host inicial y deriva valores iniciales de nombre de usuario/base de datos e identificador OAI del nombre de la aplicación y del host. El formulario valida locale, directorio de archivos, usuario/contraseña del administrador, correo, controlador, nombre de base y zona horaria.

El formulario acepta `timeZone`, `locale`, `additionalLocales`, `filesDir`, datos del administrador, parámetros de base de datos, `oaiRepositoryId` y `enableBeacon`. Esta inspección corresponde al formulario web y **no demuestra por sí sola el orden exacto de preguntas ni las respuestas requeridas por el instalador CLI**. Esa secuencia aún debe verificarse en `PKP\\cliTool\\InstallTool` antes de automatizar la entrada estándar. Para la prueba se mantendrá desactivado el beacon y se utilizarán credenciales locales aleatorias, sin secretos institucionales.

#### Estado de ejecución

A la fecha de esta inspección no se había creado el proyecto Compose temporal, la red, los volúmenes, la base de datos ni contenedores bajo el prefijo `encit-ojs-uid33-`. Tampoco se había ejecutado el instalador. La decisión de ejecutar la instalación con UID/GID `33:33` queda establecida para la prueba aislada, pero su resultado todavía no está validado.

**Alcance:** se documentaron las salidas de inspección compartidas por el administrador. No se modificaron imágenes, permisos, archivos, contenedores, redes, volúmenes, bases de datos ni servicios de PROD/TEST. No se ejecutó la instalación OJS ni se iniciaron worker o scheduler.


### 5.25. Secuencia CLI de instalación para la prueba UID/GID 33:33 (11-dic-2026)

Se inspeccionó el código de `PKP\\cliTool\\InstallTool::readParams()` y se confirmó la secuencia exacta de entrada estándar para el instalador CLI de OJS:

1. Locale principal (predeterminado `en`).
2. Locales adicionales (selección múltiple; vacío significa ninguno).
3. Directorio privado de archivos (`filesDir`).
4. Usuario administrador.
5. Contraseña del administrador y repetición; el instalador vuelve a preguntar hasta que coincidan.
6. Correo del administrador.
7. Controlador de base de datos.
8. Host de base de datos (predeterminado vacío).
9. Usuario de base de datos (predeterminado vacío).
10. Contraseña de base de datos (predeterminado vacío).
11. Nombre de base de datos (obligatorio).
12. Identificador del repositorio OAI (obligatorio).
13. Activación del beacon, con valor predeterminado afirmativo; para esta prueba se responderá negativamente.

El CLI ofrece `es` como locale sólo si está presente entre los locales soportados por la imagen; debe confirmarse en la salida real del instalador antes de enviar la secuencia automatizada. La selección vacía de locales adicionales es válida. Se configurará el directorio privado como `/var/ojs-files`, y el host MariaDB como `db` dentro de la red aislada. Se usarán una base de datos, usuario y contraseñas aleatorios y exclusivos de la prueba. El identificador OAI será local y exclusivo. El beacon se desactivará.

La implementación CLI no solicita zona horaria; el valor `UTC` observado anteriormente corresponde al valor inicial del formulario web y no debe confundirse con una pregunta del CLI. El CLI desactiva temporalmente el eco del terminal para leer las contraseñas, por lo que la automatización por entrada estándar deberá evitar registrar las respuestas sensibles en la salida compartida.

**Estado:** la secuencia está confirmada por inspección estática del código, pero todavía no se ha ejecutado el instalador. No se ha creado el Compose efímero, ni la base, red, volúmenes o contenedores de la prueba. La instalación sigue pendiente y deberá correr como UID/GID `33:33`.


### 5.26. Comprobación de locale español y directorios de instalación (11-dic-2026)

Se continuó la inspección estática de la imagen OJS para preparar la instalación desechable con UID/GID `33:33`.

#### Locale español y bootstrap

Una consulta PHP que cargó directamente `lib/pkp/includes/bootstrap.php` terminó con el error `Undefined constant "INDEX_FILE_LOCATION"`. La inspección de `index.php` confirmó que OJS define `INDEX_FILE_LOCATION` con la ruta del propio archivo antes de requerir el bootstrap. Por tanto, el error corresponde a que la consulta aislada no reprodujo esa inicialización; no demuestra un defecto de la imagen ni ausencia del idioma.

La búsqueda de archivos encontró los catálogos:

- `/var/www/html/locale/es/locale.po`
- `/var/www/html/locale/es_MX/locale.po`

Esto confirma que ambos catálogos existen en la imagen, pero **la presencia del archivo no sustituye la comprobación de que `es` figure en `Locale::getLocales()`**, que es la lista usada por `Installer` y por la validación del formulario de instalación. La prueba de disponibilidad del locale soportado sigue pendiente. Para Xitle se mantiene como objetivo `es`, no `es_MX`.

#### Directorios requeridos por el instalador

La lectura de `classes/install/Install.php` confirmó que la clase concreta de OJS hereda de `PKPInstall` y añade `journals` a los directorios que se crean.

La lectura de `PKPInstall::createDirectories()` confirmó que:

- El directorio indicado por `filesDir` debe existir y ser escribible.
- El directorio configurado como `public_files_dir` también debe existir y ser escribible.
- El instalador crea dentro de ambos los subdirectorios requeridos; en el directorio privado agrega además `usageStats`.

Por ello, antes de ejecutar el instalador, la configuración temporal y ambos directorios deberán estar preparados y ser escribibles por UID/GID `33:33`. No se cambiarán permisos de la imagen ni de TEST/PROD.

#### Zona horaria

`PKPInstall` inicializa la zona horaria de la base de datos sólo cuando recibe el parámetro `timeZone`, y utiliza ese mismo parámetro al escribir `general.time_zone` en la configuración. El formulario web tiene `UTC` como valor inicial, pero la secuencia CLI inspeccionada no pregunta por zona horaria. No debe asumirse que el CLI aplicará automáticamente ese valor del formulario web. Antes de la instalación se debe determinar si el CLI establece un valor por defecto para el parámetro o si queda ausente, y definir explícitamente cómo se configurará la zona horaria en la prueba.

**Estado y alcance:** inspección estática de código y archivos compartidos por el administrador. No se ejecutó el instalador, no se creó el Compose efímero ni se modificaron archivos, imágenes, permisos, bases de datos, contenedores o servicios. PROD y TEST permanecen fuera del alcance de esta prueba.


### 5.27. Bootstrap de consulta, locale soportado y zona horaria CLI (11-dic-2026)

Se intentó consultar `PKP\\facades\\Locale::getLocales()` desde PHP CLI definiendo `INDEX_FILE_LOCATION` y cargando `lib/pkp/includes/bootstrap.php`. La consulta no llegó a evaluar los locales porque la inicialización de la aplicación requiere `config.inc.php`; la imagen contiene `config.TEMPLATE.inc.php`, pero no el archivo de configuración instalado. El error `Cannot read configuration file /var/www/html/config.inc.php` es una limitación de esa consulta aislada y **no demuestra que el locale `es` esté ausente o no esté soportado**.

La inspección de `InstallTool::readParams()` confirma que el CLI recoge locale principal, locales adicionales, directorio privado, credenciales del administrador, parámetros de base de datos, identificador OAI y activación del beacon. No recoge `timeZone`.

La inspección de `PKPInstall::preInstall()` confirma que la inicialización de la zona horaria de la base de datos se ejecuta únicamente si `getParam('timeZone')` devuelve un valor. El formulario web y su valor inicial `UTC` no forman parte de la secuencia CLI. Por tanto, no se debe afirmar que la instalación CLI establezca la zona horaria en UTC. Antes de instalar se debe revisar el constructor y los valores predeterminados de `Installer`, así como el comportamiento de escritura de configuración, y decidir cómo fijar explícitamente la zona horaria de la prueba.

**Pendientes:** confirmar `es` en la lista efectiva `Locale::getLocales()` mediante una inicialización de consulta que disponga de configuración temporal; revisar si el parámetro `timeZone` recibe algún valor por defecto; verificar el destino y permisos con que se escribe `config.inc.php`.

**Alcance:** inspección de código y errores de consultas PHP aisladas compartidos por el administrador. No se ejecutó el instalador ni se crearon recursos efímeros. No se modificaron PROD, TEST, imágenes ni configuración persistente.


### 5.28. Escritura de configuración por Installer y requisito de archivo previo (11-dic-2026)

La inspección de `Installer::updateConfig()` y `ConfigParser` confirma el flujo de actualización de la configuración:

- `Installer::updateConfig()` llama a `ConfigParser::updateConfig()` usando la ruta devuelta por `Config::getConfigFileName()` (derivada del directorio base de OJS y el nombre `config.inc.php`).
- `ConfigParser::updateConfig()` devuelve error si el archivo no existe o no es legible; por tanto, el instalador no puede partir únicamente de `config.TEMPLATE.inc.php` sin preparar antes el archivo esperado.
- `ConfigParser::writeConfig()` requiere que el archivo existente sea escribible o, si no existe, que el directorio padre permita crearlo.
- La actualización conserva las opciones que no se incluyan en los parámetros y reescribe las opciones que sí se actualizan. Después se reinicia la caché de configuración.

Para la prueba desechable, el procedimiento deberá copiar el template a un `config.inc.php` temporal dentro del contenedor o de un volumen exclusivo de la prueba, con lectura y escritura para UID/GID `33:33`. No se debe montar el archivo de configuración de TEST/PROD ni cambiar permisos de la imagen. La configuración temporal deberá apuntar a la base de datos y a los directorios privados/públicos exclusivos de la prueba.

La lectura de `Installer::getParam()` confirma que devuelve `null` cuando un parámetro no está presente en el arreglo de parámetros. El fragmento revisado del constructor no aporta evidencia de un valor predeterminado para `timeZone`; sigue pendiente revisar el constructor completo y cualquier asignación explícita antes de decidir cómo fijar la zona horaria en la instalación CLI.

**Estado y alcance:** inspección estática del código de instalación compartido por el administrador. No se ejecutó el instalador ni se creó el entorno efímero. No se modificaron imágenes, permisos, configuración, bases de datos, contenedores o servicios de TEST/PROD.


### 5.29. Validación efectiva de locales y zona horaria del instalador CLI (11-dic-2026)

Se realizó una consulta PHP dentro de un contenedor desechable sin red, copiando `config.TEMPLATE.inc.php` a `config.inc.php` únicamente en la capa efímera del contenedor para permitir el bootstrap de OJS. La consulta de `PKP\\facades\\Locale::getLocales()` devolvió, entre otros, `es` y `es_MX`; ambos aparecen en la lista efectiva de locales soportados. Para Xitle se conserva `es` como idioma principal.

La inspección del constructor completo de `Installer` confirma que recibe `$params` y los asigna directamente a `$this->params`; no introduce valores predeterminados. La búsqueda de referencias a `timeZone` en el código de instalación encontró:

- El formulario web define `UTC` como valor inicial (`InstallForm.php`).
- El CLI no solicita ese campo en la secuencia de preguntas previamente inspeccionada.
- `PKPInstall::preInstall()` inicializa la zona horaria de la base sólo si `getParam('timeZone')` devuelve un valor.
- `PKPInstall::createConfig()` usa ese parámetro al actualizar `general.time_zone`.

Por tanto, no se puede inferir que la instalación CLI establezca UTC por defecto. Antes de ejecutar la prueba se debe revisar cómo `InstallTool` construye el arreglo de parámetros y si existe una vía soportada para suministrar `timeZone=UTC` sin modificar el código de la imagen ni interferir con las preguntas interactivas. No se ha ejecutado todavía el instalador.

**Estado y alcance:** locale `es` confirmado mediante bootstrap con configuración temporal; comportamiento de zona horaria confirmado por inspección estática. El contenedor de consulta fue desechable y sin red. No se creó el Compose de prueba, base de datos, red, volúmenes ni instalación OJS. No se modificaron PROD/TEST ni recursos persistentes.


### 5.30. Parámetros del CLI y ausencia de entrada para timeZone (11-dic-2026)

La inspección de `InstallTool` y `tools/install.php` confirma que la instalación CLI no ofrece un argumento ni una pregunta interactiva para `timeZone`:

- `OJSInstallTool::readParams()` delega la lectura de parámetros a `InstallTool::readParams()` y después pregunta únicamente si se instala la aplicación.
- La lista de preguntas CLI incluye locale principal y adicionales, `filesDir`, cuenta administradora, motor y parámetros de base de datos, identificador OAI y activación del beacon; no incluye `timeZone`.
- `InstallTool::install()` construye `new Install($this->params)` y ejecuta el instalador con ese arreglo.
- El constructor de `Installer` asigna el arreglo recibido sin agregar valores predeterminados. Por tanto, no existe evidencia de que `timeZone` se complete automáticamente en el flujo CLI.

No se debe intentar suministrar `timeZone=UTC` como argumento de consola: el código revisado no procesa argumentos de ese tipo. Tampoco se modificará la imagen para inyectar el parámetro. Para la prueba aislada se revisará el bloque de `PKPInstall::createConfig()` y el valor correspondiente en el template. La base de datos desechable se configurará en UTC; después se verificará qué valor quedó en `general.time_zone` y, si procede, se ajustará únicamente la configuración temporal de la prueba.

**Estado y alcance:** inspección estática de `InstallTool` y `tools/install.php) compartida por el administrador. No se ejecutó el instalador ni se creó infraestructura efímera. No se modificaron PROD/TEST, la imagen ni recursos persistentes.


### 5.31. Tratamiento de time_zone por ConfigParser durante la instalación CLI (11-dic-2026)

Se completó la inspección de `PKPInstall::createConfig()`, `Installer::updateConfig()` y `PKP\\config\\ConfigParser::updateConfig()` para determinar qué ocurre con la zona horaria durante la instalación CLI.

La plantilla `config.TEMPLATE.inc.php` contiene explícitamente:

```ini
time_zone = "UTC"
```

Sin embargo, `PKPInstall::createConfig()` incluye explícitamente `general.time_zone` en el arreglo que entrega a `updateConfig()`, asignándole `$this->getParam('timeZone')`. La inspección anterior confirmó que el CLI no solicita ese parámetro y que el constructor de `Installer` no introduce valores predeterminados; por ello, `getParam('timeZone')` devuelve `null`.

El código de `ConfigParser::updateConfig()` establece que los parámetros no incluidos en el arreglo permanecen sin cambios. No obstante, `time_zone` sí está incluido. Para cada variable incluida, el parser toma el valor recibido, lo procesa y reconstruye la línea de configuración. En consecuencia, no se conserva el UTC de la plantilla por el mero hecho de que el parámetro CLI esté ausente. Con el valor nulo observado, el código puede generar una asignación vacía; el resultado exacto deberá verificarse leyendo el archivo generado en la instalación desechable.

La escritura posterior se realiza mediante `ConfigParser::writeConfig()`, que exige que el archivo existente sea escribible o que su directorio padre permita crearlo. El instalador reinicia después la caché de configuración.

**Decisión para la prueba UID/GID 33:33:**
- No modificar la imagen ni su plantilla.
- Ejecutar la instalación sólo en el entorno efímero autorizado.
- Leer el `config.inc.php` resultante y comprobar el valor efectivo de `general.time_zone`.
- Si quedó vacío o distinto de UTC, corregir exclusivamente el archivo temporal de esa instancia a `time_zone = "UTC"`, con permisos adecuados para `33:33`.
- Comprobar separadamente la zona horaria de la sesión/conexión MariaDB; el CLI no ejecuta `initializeDatabaseTimeZone()` cuando `timeZone` está ausente, por lo que no se presume que la sesión quede configurada por el instalador.

**Estado y alcance:** conclusión derivada de la lectura de código y de la salida compartida por el administrador. Todavía no se ha ejecutado el instalador ni se ha creado el Compose efímero, la base de datos o los directorios de la prueba. No se modificaron PROD, TEST, la imagen, la plantilla ni recursos persistentes.


### 5.32. Instalación CLI OJS desechable como UID/GID 33:33 y revisión de colas (11-dic-2026)

Se completó en el host `pruebas` una instalación aislada y desechable de OJS 3.5.0-6 para validar que la instalación y los procesos auxiliares puedan ejecutarse como `www-data` (UID/GID `33:33`). El proyecto Compose utiliza el prefijo exclusivo `encit-ojs-uid33`, una red bridge interna sin conectividad externa ni puertos publicados, un volumen MariaDB nuevo y directorios temporales independientes. No se reutilizaron datos, configuraciones, volúmenes ni redes de PROD o TEST.

#### Preparación y aislamiento

- Imagen OJS: `git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.
- Imagen MariaDB: `mariadb:11.8.9@sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`.
- Compose: proyecto `encit-ojs-uid33`, red `encit-ojs-uid33_isolated` con `internal: true`, volumen `encit-ojs-uid33_db-data`; no se publicaron puertos.
- Archivos temporales bajo `/srv/encit/tmp/encit-ojs-uid33`. El archivo `.env` quedó `root:root` modo `600`; no se incorporaron credenciales ni contraseñas al registro documental.
- La copia temporal de `config.inc.php` y los directorios privados/públicos/cache pertenecieron a `www-data:www-data`. El archivo de configuración tuvo modo `660`; los directorios tuvieron modo `750`.
- Se verificó que el proceso OJS se ejecutaba como `uid=33(www-data) gid=33(www-data)` y que podía escribir en `/var/ojs-files`, `/var/www/html/public` y `/var/www/html/cache`.
- MariaDB alcanzó estado `healthy`. `@@system_time_zone` devolvió `UTC` y `TIMEDIFF(NOW(), UTC_TIMESTAMP())` devolvió `00:00:00`. Desde OJS se validó la conexión a la base desechable `ojs_uid33_test`; la sesión devolvió `SYSTEM`, con diferencia respecto de UTC igual a cero.

#### Resultado de la instalación

El instalador CLI se ejecutó como UID/GID `33:33`, con idioma principal `es`, locales adicionales vacíos, directorio privado `/var/ojs-files`, base de datos aislada y beacon desactivado. Se utilizaron credenciales aleatorias locales y exclusivas de la prueba; no se documentan los valores.

El instalador informó:

```text
[post-install]
Successfully installed version 3.5.0.6
```

La salida mostró la ejecución de las migraciones de OJS/PKP y la creación de datos y configuración. También aparecieron dos mensajes `Connection to "process /usr/sbin/sendmail -bs" has been closed unexpectedly`; no impidieron completar la instalación. No se configuró SMTP ni se utilizaron credenciales institucionales.

Las verificaciones posteriores confirmaron:

- `general.installed = On`.
- 132 tablas en la base `ojs_uid33_test`, incluidas `users`, `journals`, `jobs` y `failed_jobs`.
- Configuración y directorios conservan propietario `www-data:www-data`; los directorios necesarios continúan siendo escribibles por UID/GID `33:33`.
- El instalador dejó inicialmente `general.time_zone` vacío, tal como se había anticipado por la ausencia del parámetro `timeZone` en el flujo CLI. Se corrigió únicamente el `config.inc.php` temporal para establecer `time_zone = "UTC"`; una lectura posterior con `parse_ini_file()` devolvió `'UTC'`.
- La configuración temporal mantiene `trust_x_forwarded_for = Off` y `force_ssl = Off`; estos valores pertenecen exclusivamente a esta prueba aislada y no son una recomendación para PROD.

#### Inspección de jobs y scheduler (sin ejecutar tareas)

Después de la instalación se consultó `jobs.php list`. OJS informó `Hay 0 trabajos en cola`; la tabla de paginación no mostró trabajos pendientes. La consulta fue de lectura y no ejecutó ni consumió trabajos.

Se consultó `scheduler.php list`, que informó `Timezone: UTC (config: general.time_zone)` y mostró los eventos programados predeterminados de PKP/OJS. Entre ellos:

- `PKP\\task\\ProcessQueueJobs` está programado cada minuto (`* * * * *`).
- `PKP\\task\\RemoveFailedJobs` y `PKP\\task\\RemoveExpiredInvitations` aparecen diariamente.
- `PKP\\task\\StatisticsReport`, `PKP\\task\\RemoveUnvalidatedExpiredUsers`, `PKP\\task\\UpdateRorRegistryDataset` y `PKP\\task\\EditorialReminders` aparecen mensualmente.
- También figuran tareas de geolocalización IP, DOAJ, recordatorios de revisión, depósito DOI, suscripciones, estadísticas de uso y notificaciones de acceso abierto.

La lista reporta próximas ejecuciones según el reloj de la instancia y su zona UTC. La consulta `list` sólo enumeró la programación; no ejecutó tareas. En particular, no se ejecutaron `scheduler.php run/work/test` ni `jobs.php run/work/test`, y no se inició un daemon worker o scheduler.

**Implicación para la siguiente prueba:** `ProcessQueueJobs` conecta la programación del scheduler con el procesamiento de la cola de jobs. Antes de arrancar un scheduler persistente o ejecutar una tarea, se deben revisar los efectos de las tareas listadas y definir una prueba controlada. La cola vacía confirma que al momento de la inspección no había trabajos pendientes, pero no demuestra todavía el funcionamiento del worker ni del scheduler.

#### Alcance y conclusión

La prueba confirma que OJS 3.5.0-6 puede instalarse mediante CLI como UID/GID `33:33`, completar las migraciones, crear la estructura de tablas y mantener la propiedad/escritura de los directorios requeridos. También confirma que el CLI deja vacía la zona horaria de configuración si no recibe `timeZone`; en esta prueba se corrigió exclusivamente el archivo efímero y se validó que el scheduler leyera UTC.

No se modificaron PROD ni TEST, sus servicios, datos, imágenes, archivos, permisos o configuraciones. No se modificó Gitea ni Jenkins. No se ejecutaron jobs ni tareas programadas; la validación funcional de worker y scheduler permanece pendiente.



### 5.33. Encolado controlado de TestJobSuccess en la cola de pruebas (11-dic-2026)

Se inició la validación funcional de la cola de trabajos en el entorno desechable `encit-ojs-uid33`, sin involucrar TEST ni PROD.

#### Estado previo y contexto de ejecución

- Los contenedores `encit-ojs-uid33-ojs-1` y `encit-ojs-uid33-db-1` estaban activos; MariaDB reportó estado `healthy`.
- La imagen OJS y la imagen MariaDB corresponden a los digests registrados en la sección 5.32.
- La primera invocación de `docker compose exec` como usuario no privilegiado falló con `open .../.env: permission denied`. No llegó a ejecutar el comando PHP.
- La misma operación se repitió con `sudo docker compose exec`, respetando el modo `600` del archivo `.env`; no se cambiaron permisos ni propietarios.
- Antes del encolado, la consulta de conteo de trabajos por cola no produjo filas y el conteo de `failed_jobs` devolvió `0`. La salida vacía del primer conteo no permite afirmar por sí sola que todas las colas estuvieran vacías ni cuantificar la cola especial de pruebas.

#### Encolado

Dentro del contenedor OJS se invocó, desde el host mediante Docker Compose:

```bash
php /var/www/html/lib/pkp/tools/jobs.php test --only=success
```

La ejecución se realizó con `sudo docker compose exec -T ojs` y OJS devolvió:

```text
[OK] El trabajo de prueba ejecutado con éxito está vinculado a la cola
     queuedTestJob
```

El parámetro `--only=success` limita el despacho a `TestJobSuccess`; no se solicitó el trabajo de fallo. La operación confirma el despacho/encolado del trabajo exitoso en la cola especial `queuedTestJob`, pero **no confirma que el trabajo haya sido consumido ni ejecutado**.

#### Estado y siguiente control

En este punto no se ha ejecutado `jobs.php run`, `jobs.php work`, `scheduler.php run` ni `scheduler.php work`; tampoco se inició un worker o scheduler persistente. No se debe procesar la cola hasta consultar directamente en MariaDB el número y contenido de los trabajos de `queuedTestJob`, confirmar que hay exactamente un `TestJobSuccess` y que no existen otros trabajos en esa cola, y volver a verificar que `failed_jobs` está vacío. Sólo después de esa comprobación se podrá valorar la ejecución única y acotada del trabajo de prueba.

**Alcance:** operación limitada a la base, red, volumen, configuración y contenedores desechables `encit-ojs-uid33`. No se modificaron PROD ni TEST, sus servicios o datos, la imagen, Jenkins o Gitea. No se alteraron permisos del `.env` ni se ejecutaron tareas programadas.


### 5.34. Ejecución única de TestJobSuccess en queuedTestJob (11-dic-2026)

Se continuó la prueba funcional en el entorno desechable `encit-ojs-uid33`, después de inspeccionar directamente la tabla `jobs` de MariaDB.

#### Inspección previa de la cola

La consulta SQL de sólo lectura identificó un único registro en `queuedTestJob`:

- `id = 1`
- `queue = queuedTestJob`
- `attempts = 0`
- `reserved_at = NULL`
- `command_name = PKP\\jobs\\testJobs\\TestJobSuccess`

El conteo por cola indicó `queuedTestJob = 1`; el conteo de `failed_jobs` fue `0`. No se mostró el payload completo del trabajo.

#### Ejecución acotada

Desde el host `pruebas`, fuera del contenedor, se ejecutó:

```bash
cd /srv/encit/tmp/encit-ojs-uid33
sudo docker compose exec -T ojs \
  php /var/www/html/lib/pkp/tools/jobs.php run --test --once
```

El proceso PHP se ejecutó dentro del contenedor OJS con el UID/GID `33:33` configurado para el servicio. La salida confirmó:

```text
[2026-12-11 20:37:26][1] Processing: PKP\\jobs\\testJobs\\TestJobSuccess
Test success job
[2026-12-11 20:37:26][1] Processed:  PKP\\jobs\\testJobs\\TestJobSuccess

[OK] Se ha completado la ejecución de 1 trabajos en la cola llamada
     queuedTestJob.
```

Esto confirma que el worker tomó y ejecutó el trabajo de prueba exitosamente. La implementación de `TestJobSuccess::handle()` escribe el mensaje `Test success job` en el registro de errores de PHP; no envía correos ni realiza operaciones editoriales.

#### Verificación posterior y alcance

La consulta posterior de sólo lectura se repitió y su salida completa mostró únicamente `failed_jobs = 0`. Las dos consultas anteriores no devolvieron filas: `jobs` no contenía registros en `queuedTestJob` y tampoco había registros en ninguna otra cola. Por tanto, se confirma que el trabajo fue retirado de la cola después de su ejecución, que no quedaron trabajos pendientes en esta base de datos y que no se registraron trabajos fallidos.

La prueba confirma el ciclo de despacho y ejecución de un único `TestJobSuccess` en la cola especial `queuedTestJob`, utilizando `--test --once`. No se ejecutó `jobs.php work`, no se inició un worker persistente y no se ejecutó ninguna tarea del scheduler.

**Alcance:** prueba limitada a los contenedores, red, volumen, configuración y base de datos desechables `encit-ojs-uid33`. No se modificaron TEST ni PROD, sus servicios o datos, Jenkins, Gitea ni la imagen desplegada.

### 5.35. Inspección de actividad del worker y scheduler en PROD (11-dic-2026)

Se revisaron los registros recientes de los servicios `worker` y `scheduler` en el host `produccion`, sin modificar contenedores ni configuración.

#### Worker

La consulta de las últimas dos horas filtrada por mensajes de procesamiento, finalización, fallos, excepciones, errores y jobs no devolvió líneas.

Este resultado **no demuestra que el worker esté detenido ni que la cola esté vacía**. Es compatible con un worker en espera cuando no hay trabajos disponibles, pero también puede depender de qué salida registre el proceso y de cómo Docker capture sus mensajes. La actividad y el estado real de las colas deben contrastarse con consultas SQL de sólo lectura a las tablas `jobs` y `failed_jobs`, sin consultar ni exponer payloads.

#### Scheduler

Los registros mostraron invocaciones repetidas aproximadamente cada 60 segundos. En las ejecuciones observadas entre las 20:16 y las 20:48 UTC del 11-dic-2026 apareció el mensaje:

```text
INFO  No scheduled commands are ready to run.
```

Esto confirma que el bucle CLI del servicio invocó el scheduler durante el intervalo y que, en esas ejecuciones, no había comandos programados listos para ejecutarse. No se observaron errores en el fragmento compartido. El resultado concuerda con la configuración efectiva `schedule.task_runner = Off`: esa opción desactiva el runner interno asociado a solicitudes web, pero no impide la invocación explícita de `scheduler.php run` desde el bucle CLI del contenedor.

#### Interpretación y controles pendientes

- El worker persistente sigue siendo un proceso independiente del `job_runner` web; el valor `queues.job_runner = Off` no lo desactiva.
- La ausencia de líneas del worker en el filtro no permite concluir que haya procesado trabajos ni que no existan trabajos pendientes o fallidos.
- El scheduler está invocándose, pero en el intervalo observado no encontró comandos listos. Esto no equivale a una validación funcional de todas las tareas programadas ni de sus efectos.
- El siguiente control es consultar, sin mostrar payloads, conteos por cola, trabajos reservados, antigüedad de disponibilidad y total de `failed_jobs` en la MariaDB de PROD. Después se revisará la definición Compose de `worker` y `scheduler`, incluidos usuario, comando y montajes.

**Alcance:** lectura de logs compartidos por el administrador. No se detuvieron ni reiniciaron servicios, no se ejecutaron manualmente jobs o tareas, no se modificaron PROD ni TEST, y no se alteraron archivos, configuración, permisos, bases de datos, Jenkins o Gitea.

### 5.36. Conteo de trabajos fallidos en PROD (11-dic-2026)

El administrador ejecutó una consulta SQL de sólo lectura contra la MariaDB de producción. El resultado informado fue:

```text
trabajos_fallidos
0
```

Esto confirma que la tabla `failed_jobs` tenía cero registros en el momento de la consulta. El administrador no compartió la salida de la consulta agrupada de la tabla `jobs`; por tanto, todavía no se puede concluir si existen trabajos pendientes o reservados ni afirmar que las colas estén vacías.

**Siguiente control:** obtener un conteo total de `jobs` y, si existen registros, el desglose por cola, sin consultar ni mostrar el campo `payload`. No se ejecutaron ni eliminaron trabajos y no se modificó PROD.


### 5.37. Conteo total de trabajos pendientes en PROD (11-dic-2026)

El administrador ejecutó una consulta SQL de sólo lectura contra la tabla `jobs` de la MariaDB de producción. La salida compartida fue:

```text
trabajos_pendientes
0
```

El conteo total confirma que, en el momento de la consulta, la tabla `jobs` no contenía registros. Por tanto, no había trabajos pendientes en ninguna cola, incluidos los trabajos reservados, ya que el resultado corresponde al total de filas de la tabla.

En conjunto con el resultado de la sección 5.36 (`failed_jobs = 0`), se concluye que en ese instante no había trabajos encolados ni trabajos fallidos registrados en PROD. Esta observación no implica que el worker esté detenido: el servicio persistente continúa siendo independiente del procesamiento automático asociado a solicitudes web y puede consumir trabajos que se generen posteriormente. Tampoco demuestra que la cola permanezca vacía de forma permanente.

**Alcance:** consulta SQL de sólo lectura y conteo agregado; no se consultaron payloads ni se ejecutaron, reservaron o eliminaron trabajos. No se modificaron PROD, TEST, servicios, configuración, datos, Jenkins ni Gitea.


### 5.38. Inventario de tareas programadas de OJS en PROD (11-dic-2026)

El administrador ejecutó `scheduler.php list` dentro del contenedor `scheduler`, invocándolo desde el host `produccion`. La salida indicó:

```text
Timezone: America/Mexico_City (config: general.time_zone)
```

Se identificaron 14 tareas registradas:

| Tarea | Programación reportada | Efecto potencial que requiere considerar |
|---|---|---|
| `PKP\\task\\StatisticsReport` | Mensual, día 1 | Generación de informes estadísticos. |
| `PKP\\task\\RemoveUnvalidatedExpiredUsers` | Mensual, día 1 | Puede eliminar cuentas no validadas que cumplan las condiciones de expiración. |
| `PKP\\task\\UpdateIPGeoDB` | Mensual, día 10 | Actualización de la base de geolocalización IP; puede requerir descarga externa. |
| `PKP\\task\\ProcessQueueJobs` | Cada minuto | Procesamiento de la cola desde el scheduler; la configuración efectiva `process_jobs_at_task_scheduler = Off` hace que esta tarea no procese trabajos. El worker persistente es independiente. |
| `PKP\\task\\RemoveFailedJobs` | Diario | Limpieza de trabajos fallidos conforme a la retención configurada. |
| `PKP\\task\\RemoveExpiredInvitations` | Diario | Limpieza de invitaciones expiradas. |
| `PKP\\task\\UpdateRorRegistryDataset` | Mensual, día 1 | Actualización del conjunto de datos del registro ROR. |
| `APP\\plugins\\importexport\\doaj\\DOAJInfoSender` | Diario | Comunicación con DOAJ, condicionada por la configuración y habilitación del plugin. |
| `PKP\\task\\ReviewReminder` | Diario | Puede enviar recordatorios relacionados con revisiones. |
| `PKP\\task\\DepositDois` | Diario | Puede intentar depósitos de DOI en el servicio configurado. |
| `PKP\\task\\EditorialReminders` | Mensual, día 1 | Recordatorios editoriales; puede generar correos. |
| `APP\\tasks\\SubscriptionExpiryReminder` | Mensual, día 1 | Avisos relacionados con vencimientos de suscripciones. |
| `APP\\tasks\\UsageStatsLoader` | Diario | Procesamiento o carga de estadísticas de uso. |
| `APP\\tasks\\OpenAccessNotification` | Diario | Notificaciones relacionadas con publicaciones de acceso abierto. |

La lista también mostró las próximas ejecuciones calculadas en la zona horaria `America/Mexico_City`. La frecuencia registrada no demuestra que una tarea haya ejecutado su lógica ni que haya producido efectos: las tareas pueden tener condiciones internas, depender de plugins, opciones de configuración, datos pendientes o servicios externos.

#### Interpretación y precauciones

- `schedule.task_runner = Off` desactiva el runner interno asociado a solicitudes web, pero no impide que el contenedor persistente invoque explícitamente `scheduler.php run`.
- `process_jobs_at_task_scheduler = Off` evita que `ProcessQueueJobs` procese trabajos desde el scheduler. El worker persistente continúa siendo un mecanismo independiente.
- Las tareas de recordatorios y notificaciones pueden generar comunicaciones; los depósitos DOI y la integración DOAJ pueden interactuar con servicios externos.
- Las tareas de limpieza pueden modificar o eliminar registros cuando se cumplen sus condiciones.
- Las actualizaciones de conjuntos de datos pueden requerir acceso de red y modificar datos locales.

**Siguiente paso recomendado:** inspeccionar, sin ejecutar tareas, las condiciones y opciones efectivas que habilitan las operaciones con efectos externos o destructivos. En particular, revisar la configuración de correo, DOI/Crossref, DOAJ, validación de usuarios, suscripciones y retención de trabajos fallidos. No se debe ejecutar manualmente `scheduler.php run` ni `scheduler.php work` como prueba.

**Alcance:** consulta de sólo lectura mediante `scheduler.php list`. No se ejecutaron tareas manualmente ni se modificaron servicios, configuración, datos o archivos de PROD/TEST.


### 5.39. Inspección de claves de configuración y consulta inicial de plugins en PROD (11-dic-2026)

Se ejecutó una inspección de sólo lectura dentro del contenedor `web` para enumerar los nombres de las claves existentes en las secciones `general`, `email`, `queues`, `schedule` y `security` de `config.inc.php`. No se imprimieron valores.

La salida confirmó, entre otras, la presencia de claves relacionadas con:
- Zona horaria, validación de usuarios y periodo de validación.
- Transporte SMTP, remitente predeterminado y validación por correo.
- Procesamiento de colas, retención de trabajos fallidos y ejecución del scheduler.
- Seguridad de sesiones, SSL y secretos de aplicación.

La enumeración de claves no permite determinar qué funciones están activas ni cuáles son sus valores efectivos. En particular, no se inspeccionaron ni documentaron contraseñas SMTP, claves, salts ni otros secretos.

Como segundo control se intentó consultar una tabla llamada `plugins` en la base `ojs`. MariaDB respondió:

```text
ERROR 1146 (42S02): Table 'ojs.plugins' doesn't exist
```

Por tanto, esa consulta no produjo un inventario de plugins y no debe interpretarse como ausencia de plugins instalados o habilitados. Se requiere inspeccionar el esquema real de la base y localizar las tablas que almacenan la configuración de plugins antes de formular una consulta compatible con esta instalación.

**Alcance:** inspección de nombres de claves de configuración y consulta SQL fallida de sólo lectura. No se modificaron configuración, base de datos, plugins, servicios ni datos de PROD/TEST.


### 5.40. Identificación de almacenamiento de configuración de plugins en PROD (11-dic-2026)

Para corregir la consulta inicial que buscaba una tabla `plugins`, se consultó `information_schema.COLUMNS` de la base activa. El resultado identificó `plugin_settings` con las columnas `plugin_setting_id`, `plugin_name`, `context_id`, `setting_name`, `setting_value` y `setting_type`.

Este resultado identifica dónde se almacenan preferencias de plugins, pero por sí solo no determina qué plugins están habilitados. El siguiente paso de inspección será consultar únicamente las filas cuya preferencia sea `enabled`, sin seleccionar otras preferencias ni valores de configuración potencialmente sensibles.

**Alcance:** consulta de sólo lectura a metadatos de esquema. No se modificaron configuración, base de datos, plugins, servicios ni datos de PROD/TEST.


### 5.41. Preferencias `enabled` de plugins en PROD (11-dic-2026)

Se consultaron exclusivamente las filas de `plugin_settings` con `setting_name = 'enabled'`, mostrando `plugin_name`, `context_id` y el valor de habilitación.

La consulta devolvió:
- Con valor `1`: `defaultthemeplugin`, `dublincoremetaplugin`, `googlescholarplugin`, `htmlarticlegalleyplugin`, `informationblockplugin`, `jatstemplateplugin`, `languagetoggleblockplugin`, `lensgalleyplugin`, `makesubmissionblockplugin`, `pdfjsviewerplugin`, `staticpagesplugin`, `subscriptionblockplugin`, `tinymceplugin`, `usageeventplugin` y `webfeedplugin`.
- Con valor `0`: `developedbyblockplugin`.

Algunos plugins presentan filas con `context_id` NULL y con `context_id = 1`; otros sólo muestran el contexto 1. La consulta refleja las preferencias almacenadas y sus contextos, no constituye por sí sola un inventario exhaustivo de todos los plugins instalados ni demuestra que cada funcionalidad haya sido utilizada.

No apareció un registro `enabled` para el plugin relacionado con DOAJ en este resultado. Esto no basta para concluir que la integración DOAJ esté desinstalada o inactiva: la tarea programada `APP\\plugins\\importexport\\doaj\\DOAJInfoSender` puede estar registrada aunque sus condiciones de ejecución no se cumplan. Se requiere inspeccionar los nombres de plugins/preferencias asociados a DOAJ y DOI antes de determinar su estado funcional.

**Alcance:** consulta de sólo lectura de preferencias de habilitación. No se modificaron plugins, configuración, base de datos, servicios ni datos de PROD/TEST.
