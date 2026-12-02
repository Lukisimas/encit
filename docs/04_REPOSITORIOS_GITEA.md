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

El contenido del Dockerfile compartido comienza con
`FROM php:8.3-apache-bookworm`, declara `OJS_VERSION=3.5.0-5` y prepara
dependencias PHP/Apache. El archivo termina después de habilitar módulos Apache y
limpiar apt; no contiene instrucciones para descargar, extraer ni instalar el
paquete OJS, ni copia código de aplicación a la imagen. Por tanto, tal como está,
no construye por sí solo una imagen OJS funcional y no debe confundirse con la
imagen validada `git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6`.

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


## Corrección de revisión del Dockerfile (2-dic-2026)

Se confirma que `repos/revista/image/Dockerfile` termina en la instalación de
extensiones PHP, habilitación de módulos Apache y limpieza de apt. No hay una
etapa posterior de descarga/extracción del tarball OJS ni una copia del código OJS.
La afirmación previa de que el Dockerfile instalaba OJS era incorrecta. Antes de
usar el pipeline para construir/promover imágenes, debe corregirse y validarse el
Dockerfile contra la imagen OJS funcional ya probada. No se ha ejecutado un build
ni se ha iniciado o desplegado ningún servicio durante esta revisión.
