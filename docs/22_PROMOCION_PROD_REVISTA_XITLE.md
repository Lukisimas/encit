# Preparación del pipeline de promoción de Revista Xitle a PROD

**Fecha de incorporación documental:** 9 de diciembre de 2026
**Estado:** diseño preliminar y validación estática parcial; no está habilitado para ejecución productiva. Requiere resolver los cinco prerrequisitos operativos descritos en la sección 5 y corregir las restricciones de aprobación y escritura de `.env`.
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
