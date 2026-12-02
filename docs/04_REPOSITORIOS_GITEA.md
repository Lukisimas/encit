# Repositorios Gitea y responsabilidades

## Repositorios que no deben confundirse

| Repositorio | Responsabilidad | Archivos principales |
|---|---|---|
| Gitea encit/encit-infrastructure | Repositorio maestro y **fuente operativa** de infraestructura. | repos/revista/deploy/{development,testing,production}/, repos/revista/ci/Jenkinsfile, repos/infrastructure/. |
| Gitea encit/revista | Implementación y construcción de la imagen OJS. | Dockerfile, configuración PHP/Apache y fuentes/scripts propios de OJS. |
| GitHub Lukisimas/encit | Documentación, evidencias, revisión y espejo de archivos para PR. | docs/, repos/revista/docs/ y copias de manifiestos sujetas a revisión. |

El PR #1 de GitHub no actualiza por sí mismo Gitea ni el checkout de Jenkins.
Una modificación de un archivo en el PR debe considerarse documental/propuesta hasta
que se aplique y verifique en el repositorio Gitea que consume el pipeline.

## Rutas canónicas de Revista Xitle en el repositorio maestro

Estas rutas son relativas a la raíz de encit/encit-infrastructure:

- Compose DEV: repos/revista/deploy/development/docker-compose.yml
- Compose TEST: repos/revista/deploy/testing/docker-compose.yml
- Compose PROD: repos/revista/deploy/production/docker-compose.yml
- Plantillas de entorno: repos/revista/deploy/<entorno>/.env.example
- Pipeline: repos/revista/ci/Jenkinsfile

En el checkout Jenkins observado en pruebas, la raíz era
/srv/encit/data/jenkins/home/workspace/prueba-gitea, remoto
http://gitea:3000/encit/encit-infrastructure.git. La ruta completa del Compose
PROD era:

/srv/encit/data/jenkins/home/workspace/prueba-gitea/repos/revista/deploy/production/docker-compose.yml

**Contexto de rutas:** desde la raíz del repositorio se antepone repos/revista/;
desde el subdirectorio repos/revista se usa deploy/. Antes de ejecutar sed,
sha256sum o git, comprobar el directorio actual con pwd.
No repetir la búsqueda de ubicación mientras la estructura y pipeline no cambien.

## Regla para revisar la configuración efectiva

1. Identificar el checkout que corresponde al job Jenkins y confirmar remoto, rama y HEAD.
2. Leer los archivos en repos/revista/deploy/<entorno>/ dentro de ese checkout.
3. Registrar commit de Gitea, SHA del archivo y, cuando aplique, build/commit que consumió Jenkins.
4. Comparar con el espejo de GitHub únicamente para documentar diferencias; no asumir que está sincronizado.
5. Nunca mostrar valores de .env ni copiar secretos al repositorio documental.

No basta con inspeccionar una copia de Compose que tenga el mismo nombre. La fuente
operativa es el commit de Gitea realmente consumido por Jenkins; el host en ejecución
sólo puede afirmarse equivalente después de verificar qué commit se desplegó.

## Container Registry

El Registry utiliza el hostname privado git.infra.encit.unam.mx. Las referencias
de imagen deben documentarse completas (host, namespace, nombre y tag/digest).
No asumir que encit/ojs y encit/revista son nombres equivalentes: el nombre de
paquete publicado debe coincidir exactamente con el usado por Compose y Jenkins.

Referencias de ejemplo de otros sistemas:

- git.infra.encit.unam.mx/encit/web-frontend
- git.infra.encit.unam.mx/encit/web-backend
- git.infra.encit.unam.mx/encit/siia
- git.infra.encit.unam.mx/encit/cursos
- git.infra.encit.unam.mx/encit/moodle

Para Revista Xitle, confirmar la referencia concreta en el Registry y en el Jenkinsfile
antes de cambiar Compose o promover una imagen.

## Inspección del pipeline y archivos de imagen en Gitea (2-dic-2026)

En el checkout Jenkins de Gitea `encit/encit-infrastructure`, rama `main`,
commit inspeccionado `a75ab4ed642f7c890098356790ad822661c37ec5`, el árbol contiene
el Dockerfile de Revista Xitle en:

`repos/revista/image/Dockerfile`

Por tanto, la ruta del Dockerfile existe dentro del repositorio maestro; no debe
confundirse con la raíz del repositorio de aplicación Gitea `encit/revista`.
El árbol también contiene archivos equivalentes de otros proyectos, por lo que
el contexto de construcción debe seleccionarse explícitamente para Revista Xitle.

El Dockerfile completo sí descarga y extrae el paquete oficial de release de PKP:
usa `OJS_URL=https://pkp.sfu.ca/ojs/download/ojs-${OJS_VERSION}.tar.gz`, extrae
`/tmp/ojs-${OJS_VERSION}` en `/var/www/html`, crea los directorios de archivos,
cache y public, y asigna propiedad a `www-data`. También copia la configuración PHP
y Apache desde `image/`, habilita `encit-ojs` y valida extensiones PHP críticas.
Por tanto, sí contiene la instalación del código OJS; la observación previa basada
en una salida truncada era incorrecta. SHA-256 reportado para este archivo:
`408593441b6c5a35ebb488b08b660dec1eee6eba760736e467c4e74598be2d67`.

El Compose DEV y TEST mostrado utiliza
`${REGISTRY}/encit/ojs:${IMAGE_TAG}`, mientras que el artefacto OJS publicado
y descargado en PROD es
`git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6`. Los ejemplos DEV/TEST
mantienen `IMAGE_TAG=3.5.0-5-REPLACE_WITH_TESTED_TAG` y MariaDB `11.8`.
Esto confirma una divergencia de namespace/tag y una referencia flotante en esos
manifiestos; no demuestra por sí solo qué imagen consume un job Jenkins ni qué
versión está aplicada en DEV/TEST.

El árbol confirma la presencia de `repos/revista/ci/Jenkinsfile`; la única
referencia recuperada en la búsqueda documental fue `checkout scm`. Aún debe
identificarse la configuración efectiva del job Jenkins (repositorio SCM,
rama y Script Path / tipo de job) antes de cambiar el pipeline. No se ha iniciado
ningún servicio ni modificado PROD como resultado de esta inspección.


## Revisión detallada de Compose PROD y Jenkinsfile (2-dic-2026)

Se volvió a leer el contenido completo de los cuatro archivos desde
`FETCH_HEAD` del checkout de Jenkins. El repositorio `main` se encontraba
actualizado y limpio en `a75ab4ed642f7c890098356790ad822661c37ec5`.

### Compose PROD

SHA-256 de `repos/revista/deploy/production/docker-compose.yml`:
`099b61bb57c18e5bf5abe516f64416bcbe314100341252822862b937bb36cfab`.

Hallazgos:

- MariaDB usa `mariadb:11.8`, tag flotante; TEST validado usa
  `mariadb:11.8.9`.
- Web, worker y scheduler usan `${REGISTRY}/encit/ojs:${IMAGE_TAG}`,
  que no coincide con la imagen OJS disponible y probada:
  `git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6`.
- Los tres servicios están conectados a `ojs_internal` y
  `encit_prod_edge`. Sólo `web` necesita la red edge y el alias
  `revista-prod-web`; worker y scheduler deben permanecer sólo en
  `ojs_internal`.
- Los volúmenes `OJS_FILES_DIR` y `OJS_PUBLIC_DIR` apuntan a
  `/srv/encit/data/revista/prod`, aunque los directorios persistentes de
  producción fueron preparados en `/data/encit/data/revista/prod/{files,public}`.
- La plantilla PROD conserva `PUBLIC_BASE_URL=https://revista.encit.unam.mx`;
  el hostname público vigente es `https://xitle.encit.unam.mx`.

SHA-256 de `repos/revista/deploy/production/.env.example`:
`b038739db0d45bc43505966ea928a60922b27f12bb353a52e775ad35f0b489cd`.
La plantilla contiene placeholders, no credenciales reales; no debe copiarse a
un archivo `.env` de producción sin generar y proteger secretos.

### Jenkinsfile

SHA-256 de `repos/revista/ci/Jenkinsfile`:
`d28761a22b9c8b66f89e815d2ba57db5e5a52484c0a09f814fc4051b2b8e8f14`.

- Define `IMAGE=${REGISTRY}/encit/ojs` y `OJS_VERSION=3.5.0-5`,
  incompatibles con la referencia probada `encit/revista:ojs-3.5.0-6`.
- El build ejecuta `docker build ... -f image/Dockerfile ... .`.
  En el checkout observado, el Dockerfile está en
  `repos/revista/image/Dockerfile` y sus archivos `COPY image/...`
  requieren que el contexto sea `repos/revista`. La orden actual sólo sería
  coherente si el directorio de trabajo del pipeline fuera precisamente
  `repos/revista`; la configuración SCM/Script Path y el directorio de trabajo
  efectivo del job aún no se han verificado.
- TEST y la aprobación PROD siguen usando hostname `revista.test...` y
  `revista.encit...`, no los hostnames Xitle actuales.
- El stage PROD cambia el tag de `.env`, hace backup y ejecuta
  `docker compose up -d`; no se ejecutó durante esta revisión.

SHA-256 del Dockerfile:
`408593441b6c5a35ebb488b08b660dec1eee6eba760736e467c4e74598be2d67`.
El Dockerfile sí descarga y extrae el release OJS indicado por
`OJS_VERSION`, y copia los archivos de configuración PHP/Apache.

Estos hallazgos describen los archivos del commit de Gitea indicado; no prueban
que esos manifiestos estén aplicados en producción ni que el job Jenkins use
actualmente ese Jenkinsfile. No se ha iniciado ningún servicio, hecho un build,
ejecutado un despliegue ni modificado el host PROD.


## Reconciliación consciente de la imagen OJS publicada (2-dic-2026)

La imagen descargada y verificada en PROD **no fue generada por el Jenkinsfile actual**.
Se construyó y validó previamente en TEST desde el repositorio de aplicación
Gitea `encit/revista`, con el paquete oficial OJS **3.5.0-6**. Se publicó
manualmente, sin reconstruir el artefacto validado, con la referencia:

`git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6`

El digest publicado y descargado es
`sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`.
Coincide con el ID de imagen validado en TEST y con el RepoDigest observado
en PROD. En TEST se conservó la etiqueta local
`encit/revista:ojs-3.5.0-6-test`; el sufijo `-test` identifica la etiqueta
local de validación, no otra versión del producto. La publicación en Registry
omitió deliberadamente ese sufijo.

La discrepancia con Gitea `encit/encit-infrastructure` es real y debe
corregirse al diseñar el pipeline: su Jenkinsfile todavía declara
`IMAGE=${REGISTRY}/encit/ojs` y `OJS_VERSION=3.5.0-5`, mientras que el
artefacto real está publicado en `encit/revista:ojs-3.5.0-6`. Ese Jenkinsfile
no produjo el artefacto ya validado; no se debe atribuir retrospectivamente
la publicación a Jenkins ni reconstruir PROD para resolver la diferencia.
La alineación futura debe conservar el namespace y versión efectivos y adoptar
el flujo build-once/promote-many por digest OCI documentado en
`docs/18_DISENO_CICD_XITLE_OJS.md`.

La imagen en PROD está descargada y verificada, pero **no está ejecutándose**:
no se han iniciado los contenedores OJS/MariaDB ni desplegado la aplicación.


### Fuente exacta del build validado y Dockerfile del repositorio maestro

La construcción que produjo el artefacto publicado se realizó desde el checkout
del repositorio de aplicación Gitea `encit/revista`, rama
`feature/ojs-3.5-dockerfile`, commit `c8ffebc`. La evidencia operativa
describe la transmisión al build de los archivos `Dockerfile` y
`docker/php/encit-ojs.ini` de ese checkout. Por separado, el repositorio
maestro `encit/encit-infrastructure` contiene
`repos/revista/image/Dockerfile` (SHA-256
`408593441b6c5a35ebb488b08b660dec1eee6eba760736e467c4e74598be2d67`).

Son rutas/repositorios distintos. No hay evidencia suficiente para afirmar que
ambos Dockerfiles sean idénticos ni que el Dockerfile del repositorio maestro
haya producido la imagen publicada. Por tanto, el Jenkinsfile no debe
"corregirse" simplemente cambiando `-f image/Dockerfile` por
`-f repos/revista/image/Dockerfile` y construir con el contexto del repositorio
maestro. El diseño correcto debe hacer checkout explícito del repositorio de
aplicación, registrar su rama y SHA, y construir desde ese árbol; la política
de rama/tag de aplicación debe definirse para evitar builds de una rama de
feature como release productivo.
