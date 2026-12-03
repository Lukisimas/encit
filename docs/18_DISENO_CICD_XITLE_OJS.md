# Diseño de CI/CD para Revista Xitle (OJS)

**Fecha:** 26 de noviembre de 2026  
**Estado:** diseño inicial y evolución del pipeline; consultar las secciones 67 y posteriores para el estado de implementación documentado al 3 de diciembre de 2026.  
**Rama de origen:** `docs/storage-xitle-hostnames` (integrada en `main` mediante el PR #1).

## 1. Objetivo y principios

Definir el flujo automatizado para construir, probar, publicar y desplegar Revista Xitle (OJS) en DEV/TEST y PROD utilizando la plataforma común Gitea + Jenkins.

Principios obligatorios:

1. **Build once, promote many:** construir una sola imagen de aplicación por commit candidato. La imagen validada en TEST será exactamente la que se promueva a PROD.
2. **Inmutabilidad:** etiquetar la imagen con el SHA completo del commit y desplegar por digest OCI (`sha256:...`), nunca con `latest` ni con una etiqueta mutable como única referencia.
3. **Separación de entornos:** TEST se despliega en el host de control `10.129.100.2` (VLAN 50); PROD en `10.129.101.2` (VLAN 51). Las variables, datos, bases de datos, volúmenes y credenciales son independientes.
4. **Promoción controlada:** PROD requiere aprobación humana explícita después de que TEST pase healthcheck y smoke tests.
5. **Rollback preparado:** conservar el digest anterior y un respaldo consistente de la base de datos y archivos antes de liberar una versión que pueda modificar el esquema o los datos.
6. **Sin secretos en Git ni en los logs:** Jenkins Credentials y archivos locales protegidos en cada host; nunca imprimir tokens, contraseñas, claves o archivos `.env`.
7. **No reconstruir en producción:** el host PROD sólo descarga el digest ya publicado y validado.

## 2. Arquitectura y recorrido

```mermaid
flowchart TD
    A["Commit / Pull Request en Gitea"] --> B["Jenkins: checkout y validaciones"]
    B --> C["Build OJS en Docker-in-Docker"]
    C --> D["Pruebas de imagen y configuración"]
    D --> E["Push a Gitea Container Registry"]
    E --> F["Resolver y registrar digest OCI"]
    F --> G["Deploy TEST: 10.129.100.2"]
    G --> H["Healthcheck + smoke tests"]
    H --> I{"Aprobación de liberación"}
    I -->|Rechazada| J["Detener promoción; TEST permanece"]
    I -->|Aprobada| K["Backup PROD y preflight"]
    K --> L["Pull del mismo digest en PROD"]
    L --> M["Deploy PROD: 10.129.101.2"]
    M --> N["Healthcheck y smoke tests PROD"]
    N --> O["Registrar release y digest"]
```

**Componentes existentes y comprobados:**

- Gitea `1.27.1` con Packages/Container Registry habilitado.
- Jenkins en el host de control, con Docker CLI.
- Docker-in-Docker `docker:29-dind`, accesible desde Jenkins por `tcp://docker-dind:2376` con TLS.
- DNS de DinD hacia OPNsense `10.129.100.1`, que resuelve `git.infra.encit.unam.mx` a `10.129.100.2`.
- HTTPS y confianza de la CA interna validados desde Jenkins.
- API de Gitea autenticada y operaciones Registry login/push/pull probadas con una imagen temporal.

**Todavía no comprobado:**

- Estructura final del repositorio `repos/revista`, Dockerfile y contexto exacto de build.
- Versión de OJS, plugins, extensiones PHP y proceso de actualización.
- Conectividad de Jenkins hacia SSH de ambos hosts y mecanismo de despliegue remoto.
- Compose de OJS para TEST y PROD, rutas persistentes y healthcheck real.
- Namespace definitivo del paquete y política de retención.
- Webhook Gitea → Jenkins y job de pipeline desde SCM.

## 3. Identidad de imagen y nomenclatura

Nombre propuesto (el OWNER debe confirmarse en Gitea antes de implementar):

```text
git.infra.encit.unam.mx/<OWNER>/ojs:<GIT_COMMIT_SHA>
git.infra.encit.unam.mx/<OWNER>/ojs@sha256:<OCI_DIGEST>
```

- La etiqueta con SHA completo facilita rastrear el commit.
- El digest OCI es la referencia autoritativa para desplegar y promover.
- Jenkins debe guardar como artefacto de release un manifiesto pequeño con: repositorio Git, commit SHA, fecha UTC, referencia etiquetada, digest, resultado de pruebas y entornos donde se desplegó.
- No incluir secretos ni valores de configuración en ese manifiesto.
- La etiqueta `smoke-1` utilizada en la prueba de Registry fue temporal y no es una versión de OJS.

El OWNER no se fija en este diseño porque aún debe verificarse si el paquete se alojará bajo una organización o bajo la cuenta técnica `jenkins`. Se recomienda un namespace institucional/de proyecto, no usar la cuenta personal de un operador.

## 4. Contrato del repositorio de aplicación

La ruta del Jenkinsfile y el contexto Docker deben confirmarse al inspeccionar `repos/revista`. Como objetivo de organización, el repositorio debería contener:

```text
repos/revista/
├── Jenkinsfile
├── Dockerfile
├── .dockerignore
├── docker/
│   ├── compose.test.yml
│   └── compose.prod.yml
├── config/
│   └── (plantillas no secretas)
└── tests/
    ├── image-smoke.sh
    └── http-smoke.sh
```

Esto es una estructura objetivo, no un inventario de archivos que ya existan. No duplicar configuraciones secretas ni datos persistentes en el repositorio.

La imagen debe encapsular el código de OJS, plugins y dependencias de aplicación fijadas por versión. No debe contener:

- `config.inc.php` de un entorno real ni credenciales.
- Datos de usuarios, artículos, archivos privados o respaldos.
- Volúmenes de datos ni directorios de almacenamiento persistente.
- Claves privadas, certificados TLS o tokens.

La configuración específica de entorno y el almacenamiento persistente se montarán en runtime. La base de datos MariaDB y el directorio de archivos de OJS permanecen fuera de la imagen y tienen ciclo de respaldo propio.

## 5. Etapas del pipeline

### 5.1 Checkout y validación

- Obtener el commit exacto desde Gitea.
- Rechazar builds sin SHA identificable o sobre un workspace sucio.
- Validar sintaxis de Dockerfile, Compose y scripts.
- Ejecutar análisis estático y pruebas disponibles en el repositorio.
- No permitir que PR de forks o ramas no confiables accedan a credenciales de Registry o despliegue.

### 5.2 Build único

- Usar el daemon DinD ya validado.
- Construir desde el contexto acordado de `repos/revista`.
- Etiquetar con SHA completo del commit.
- Aplicar versiones fijadas para imagen base, OJS, plugins y dependencias; evitar `latest`.
- Registrar metadatos OCI de origen (commit y repositorio).
- No pasar secretos de build mediante argumentos Docker ni copiarlos a capas.

### 5.3 Pruebas de imagen

Como mínimo:

- La imagen inicia el proceso esperado.
- Extensiones PHP requeridas y configuración básica están presentes.
- El servidor HTTP interno inicia y responde.
- Los permisos de directorios escribibles son correctos para el usuario de runtime.
- No existen archivos de configuración real ni secretos en las capas.
- Un escaneo de vulnerabilidades puede añadirse cuando se elija herramienta y política.

Estas pruebas no sustituyen la validación de integración con MariaDB ni los smoke tests HTTP del entorno TEST.

### 5.4 Publicación y digest

- Login al Registry con Jenkins Credentials, usando una credencial con mínimo `read:package` y `write:package` para el namespace de publicación.
- Push de la imagen etiquetada por SHA.
- Obtener el digest del manifiesto publicado desde el resultado de push o una consulta verificable al Registry.
- Volver a descargar por digest y verificar que la imagen está disponible.
- Persistir el digest como dato de release del mismo build.
- No utilizar credenciales globales de administrador Gitea.

### 5.5 Despliegue TEST

- Ejecutar sólo después de publicar y verificar el digest.
- Jenkins debe conectarse al host TEST mediante un mecanismo remoto explícito (preferentemente SSH restringido con usuario de despliegue dedicado); la conectividad, host key y autorización todavía deben validarse.
- En TEST, Compose recibe la referencia inmutable por variable de entorno o archivo de release local protegido, por ejemplo `OJS_IMAGE=git.infra.encit.unam.mx/<OWNER>/ojs@sha256:<OCI_DIGEST>`.
- Descargar la imagen por digest y recrear únicamente los servicios de aplicación necesarios.
- No ejecutar `docker compose down -v`, no borrar volúmenes y no reconstruir en el host.
- Ejecutar healthcheck del contenedor y smoke test HTTP contra el hostname TEST real.
- Conservar el digest desplegado y el anterior para diagnóstico/rollback.

### 5.6 Aprobación y despliegue PROD

- Un responsable autorizado aprueba la promoción en Jenkins después del resultado satisfactorio de TEST.
- Antes del cambio: verificar espacio, disponibilidad de Registry, variables/secretos de PROD, backups recientes y estado de MariaDB/almacenamiento.
- Desplegar el mismo digest OCI, sin rebuild ni retag como mecanismo de identidad.
- Ejecutar healthcheck y smoke test sobre `https://xitle.encit.unam.mx`.
- Si falla el healthcheck, detener la liberación, conservar logs y ejecutar el procedimiento de rollback autorizado.
- Registrar quién aprobó, commit, digest, hora, resultado y digest anterior.

## 6. Estrategia de despliegue y persistencia

La aplicación OJS debe ser stateless en cuanto al artefacto de código, mientras que los datos se conservan en volúmenes/directorios persistentes del entorno:

| Componente | TEST | PROD | Tratamiento |
|---|---|---|---|
| Imagen OJS | Host control / VLAN 50 | Host producción / VLAN 51 | Mismo digest inmutable |
| MariaDB | Instancia y volumen exclusivos | Instancia y volumen exclusivos | Nunca compartir entre entornos |
| Archivos de OJS | Almacenamiento exclusivo TEST | Almacenamiento exclusivo PROD | Fuera de la imagen; respaldar |
| Configuración OJS | Archivo local TEST | Archivo local PROD | Fuera de Git; permisos restrictivos |
| TLS / proxy | Nombre interno TEST | Proxy público PROD | Certificados independientes |

El directorio real de archivos de OJS y las rutas de volúmenes deben tomarse del Compose y del diseño de almacenamiento aprobado; no se fijan aquí porque aún no se ha completado la inspección del stack de revista.

## 7. Migraciones y rollback

Una reversión de imagen no garantiza revertir una migración de base de datos. Antes de liberar cambios que alteren esquema, plugins o estructura de archivos:

1. Confirmar compatibilidad de la versión nueva con el esquema existente.
2. Respaldar MariaDB y el almacenamiento de archivos con consistencia temporal.
3. Verificar que el respaldo puede leerse y que existe procedimiento de restauración.
4. Definir si la migración es reversible. Si no lo es, exigir ventana de mantenimiento y plan de recuperación probado.
5. Mantener el digest anterior y la configuración anterior de Compose.
6. En rollback, detener el despliegue nuevo, restaurar imagen/configuración compatibles y, cuando sea necesario, recuperar DB/archivos desde el respaldo consistente.

No automatizar una restauración destructiva como reacción ciega a cualquier healthcheck fallido. La restauración de datos requiere autorización y evaluación del punto de recuperación.

## 8. Credenciales y permisos mínimos

Credenciales lógicas propuestas en Jenkins (los IDs definitivos se crearán después de validar conectividad y método de despliegue):

| Credencial lógica | Uso | Permisos |
|---|---|---|
| Gitea Registry publish | Login/push/pull de imagen OJS | Sólo Packages del namespace OJS |
| Deploy TEST SSH | Ejecutar Compose en TEST | Usuario dedicado; sin sudo irrestricto si puede evitarse |
| Deploy PROD SSH | Ejecutar Compose en PROD | Usuario dedicado; acceso restringido y aprobación previa |

La credencial existente `gitea-jenkins-token` ya permitió push/pull del paquete de prueba. Antes de reutilizarla se debe confirmar su alcance y si conviene separar publicación y lectura. No documentar valores ni generar credenciales durante esta fase.

No reutilizar la misma clave SSH de TEST y PROD. La clave de producción debe tener acceso limitado al host y a las operaciones necesarias. Verificar host keys; no desactivar la validación SSH.

## 9. Disparadores y gobierno del pipeline

- Crear un job Jenkins de tipo Pipeline desde SCM que apunte al Jenkinsfile versionado en el repositorio Gitea.
- Configurar webhook Gitea sólo después de validar autenticación, endpoint y restricción de red.
- Pull Requests: checkout, validaciones y pruebas sin secretos de publicación ni despliegue.
- Rama de integración/release acordada: build, pruebas y publicación del candidato; despliegue TEST según política.
- PROD: promoción del digest ya probado con aprobación manual. No desplegar automáticamente PROD por cada push.
- El job productivo debe ser persistente y estar documentado; no volver a crear jobs inline temporales para pruebas.

Las ramas exactas (por ejemplo, `main` y `release/*`) deben alinearse con la estrategia Git real de `repos/revista`; no se presuponen en este documento.

## 10. Decisiones pendientes antes de escribir el Jenkinsfile ejecutable

| Decisión / evidencia | Motivo | Condición para cerrar |
|---|---|---|
| Inspeccionar `repos/revista` y localizar Dockerfile, Compose, scripts y versiones | Determinar contexto y comandos reales | Inventario de archivos y revisión de contenido |
| Definir rama(s) de build y release | Evitar publicar desde ramas no confiables | Aprobación del flujo Git |
| Definir OWNER y nombre del paquete OJS | Namespace y permisos Registry | Crear/confirmar namespace institucional |
| Confirmar método Jenkins → hosts | No se ha probado SSH ni el usuario de deploy | Prueba de conectividad sin cambiar servicios |
| Confirmar Compose TEST/PROD y rutas persistentes | Evitar sobrescribir datos | Revisión de manifiestos y directorios |
| Definir healthcheck y smoke tests | Criterio objetivo de aceptación | URL y comportamiento esperados |
| Revisar migraciones OJS/plugins | Riesgo de incompatibilidad de datos | Procedimiento probado y backup |
| Definir IDs/alcances de credenciales | Mínimo privilegio | Credenciales aprobadas y almacenadas en Jenkins |
| Definir retención de tags y releases | Evitar borrar imágenes aún desplegadas | Política de retención y limpieza |

## 11. Secuencia de implementación recomendada

1. Inspeccionar `repos/revista` en Gitea y documentar estructura, Dockerfile, Compose, scripts, versión OJS y plugins. Sólo lectura.
2. Revisar y normalizar el contrato de imagen y los Compose de TEST/PROD; separar imagen de configuración y datos.
3. Definir namespace y permisos del paquete en Gitea.
4. Validar conectividad SSH Jenkins → TEST/PROD y diseñar cuentas de despliegue restringidas, sin ejecutar cambios.
5. Escribir Jenkinsfile desde SCM con etapas build/test/push y despliegue TEST.
6. Probar el pipeline en una rama de integración y con un paquete de prueba controlado.
7. Validar backups/restauración y smoke tests de TEST.
8. Añadir aprobación manual y promoción del mismo digest a PROD.
9. Ejecutar el primer despliegue productivo sólo con ventana y autorización explícitas.

## 12. Criterio de aceptación del diseño

El pipeline se considerará listo para producción cuando pueda demostrarse, con registros de Jenkins:

- El commit fuente corresponde a la imagen construida.
- Una única imagen se publica con etiqueta SHA y digest verificable.
- TEST descarga y ejecuta ese digest; healthcheck y smoke tests pasan.
- La aprobación de PROD queda registrada.
- PROD descarga exactamente el mismo digest, sin build.
- Hay respaldo y rollback documentados y ensayados.
- Los secretos no aparecen en logs ni en Git.
- La release registra commit, digest, entornos, aprobación y resultado.

**Conclusión:** la plataforma actual ya probó conectividad autenticada Jenkins → Gitea y push/pull del Container Registry con una imagen temporal. El siguiente trabajo no es desplegar OJS todavía: primero hay que inspeccionar el contenido real de `repos/revista` y cerrar las decisiones de build, persistencia, migraciones y acceso remoto. Este documento define el contrato objetivo sin atribuir al repositorio o a los servidores archivos y capacidades que aún no se han verificado.

## 13. Repositorio Git de aplicación seleccionado (26-nov-2026)

El repositorio institucional destinado al proyecto queda identificado como:

- URL Gitea: [https://git.infra.encit.unam.mx/encit/revista](https://git.infra.encit.unam.mx/encit/revista)
- Organización: `encit`.
- Nombre: `revista`.
- Visibilidad: privada.
- Rama predeterminada confirmada visualmente: `main`.

El repositorio existe y el administrador puede abrirlo desde la interfaz autenticada. La API sin autenticación devolvió HTTP 404, resultado compatible con el ocultamiento de repositorios privados y que no debe interpretarse como inexistencia.

**Estado de inicialización:** no se observa todavía `README.md`; se acordó incorporar `README.md` y `.gitignore` desde el primer commit de contenido. Hasta que se agreguen, no hay evidencia de Dockerfile, Compose, código OJS, plugins ni Jenkinsfile en este repositorio.

Por tanto, el paso de inspección de estructura real se encuentra bloqueado hasta inicializar el repositorio. El siguiente paso es añadir esos dos archivos en `main`, verificar el commit y después inspeccionar el árbol. La estructura objetivo descrita en la sección 4 sigue siendo una propuesta, no un inventario.


## Estado del repositorio de aplicación tras su inicialización (26-nov-2026)

El repositorio privado Gitea `encit/revista` ya no está vacío. Se publicó en la rama `main` el commit inicial `9d1f0ce` (`docs: inicializar repositorio de Revista Xitle`), con autoría institucional de Alan Uriel Gil Casas (`alan.gil@encit.unam.mx`). El commit contiene únicamente:

- `README.md`: propósito, alcance previsto, entornos y principios operativos.
- `.gitignore`: exclusiones iniciales para secretos, configuración local, datos persistentes, artefactos y dependencias.

La identidad de Git se configuró localmente dentro del repositorio, sin alterar la configuración global del host.

Este hito sólo inicializa el control de versiones. No constituye una implementación de OJS. Antes de definir Dockerfile, Compose, Jenkinsfile, plugins o estrategia de persistencia, debe inspeccionarse el contenido real y acordarse la versión y arquitectura de OJS.


## 14. Estado de clonación en el host TEST (26-nov-2026)

El repositorio remoto privado `encit/revista` está inicializado en Gitea y contiene el commit `9d1f0ceefd44e2d04d3cc1a529ca616038ab1277` en la rama `main`, con `README.md` y `.gitignore`. Esto **no significa que exista una copia de trabajo en el servidor TEST**.

La inspección de sólo lectura realizada en `pruebas` (`10.129.100.2`) encontró estas rutas:

- `/home/administrador/encit_arquitectura_institucional/repos/revista`
- `/srv/encit/apps/revista`
- `/srv/encit/backups/revista`

La primera ruta no contiene un directorio `.git`; por ello no es una copia Git verificada. Las otras dos rutas fueron localizadas, pero no se inspeccionó su contenido ni se determinó su propósito. El comando terminó indicando que no se encontró una copia Git en las rutas examinadas. El usuario confirmó que todavía no ha clonado el repositorio en `pruebas`.

**Estado actual:** repositorio remoto disponible; clonación en TEST pendiente. No se ha inspeccionado todavía el contenido de trabajo en el host, ni se ha instalado/desplegado OJS. No crear, reutilizar ni sobrescribir contenido en las rutas encontradas sin inspeccionarlas y acordar previamente la ruta de clonación.

**Siguiente paso:** revisar las rutas candidatas de forma no destructiva, elegir una ubicación de trabajo y clonar explícitamente `https://git.infra.encit.unam.mx/encit/revista.git` en la rama `main`. Después verificar `git status`, SHA de HEAD y árbol de archivos antes de continuar con el diseño de OJS.


## 15. Referencia al diseño técnico vigente (26-nov-2026)

El diseño integral de la aplicación está documentado ahora en [docs/19_DISENO_TECNICO_REVISTA_XITLE_OJS.md](19_DISENO_TECNICO_REVISTA_XITLE_OJS.md). Ese documento es la referencia vigente para versión de OJS, PHP, MariaDB, contenedores, proxy, redes, persistencia, seguridad, operación y fases de implementación.

Aclaraciones que sustituyen las instrucciones anteriores de esta nota:

- El repositorio Gitea encit/revista está inicializado, pero **no contiene una implementación de OJS**. El contenido inicial es documental (README.md y .gitignore).
- No se debe clonar el repositorio para inspeccionar una aplicación que todavía no existe. La clonación será el inicio de la fase de implementación, después de revisar/aprobar el diseño.
- Las referencias anteriores a inspeccionar Dockerfiles, Compose, scripts, plugins o código OJS describían una hipótesis de trabajo, no archivos existentes.
- No hay todavía Dockerfile, Compose OJS, Jenkinsfile de aplicación, imagen OJS, contenedor OJS ni base de datos OJS verificados.
- El flujo build once/promote many, el digest OCI y la aprobación manual de PROD se mantienen como principios del CI/CD; su implementación depende de completar el diseño técnico y las fases de prueba.

Esta aclaración prevalece sobre las secciones 13 y 14 anteriores cuando exista contradicción. No se hicieron cambios en los servidores ni se desplegó OJS.


## 14. Reconciliación con el artefacto OJS construido y publicado (2-dic-2026)

La implementación posterior confirmó una decisión concreta que sustituye los
placeholders iniciales de este diseño:

- El paquete OJS utilizado es **3.5.0-6**, conforme a la decisión ADR-XTL-01
  y a la validación del paquete oficial.
- La imagen se construyó y validó en TEST desde el repositorio de aplicación
  Gitea `encit/revista`; no se construyó con el Jenkinsfile del repositorio
  maestro de infraestructura.
- Se publicó sin reconstrucción bajo
  `git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6`.
- Digest OCI publicado: `sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`.
  El digest coincide con la imagen validada en TEST y descargada en PROD.
- La etiqueta local de TEST fue `encit/revista:ojs-3.5.0-6-test`; el tag
  publicado en Registry omite `-test` intencionalmente. No son versiones
  diferentes ni se reconstruyó el artefacto para publicarlo.

La revisión del Jenkinsfile operativo en
`encit/encit-infrastructure` (commit
`a75ab4ed642f7c890098356790ad822661c37ec5`, SHA-256 del archivo
`d28761a22b9c8b66f89e815d2ba57db5e5a52484c0a09f814fc4051b2b8e8f14`)
encontró que aún declara el namespace `encit/ojs` y OJS `3.5.0-5`.
Es una discrepancia pendiente de alineación del pipeline; no describe el
origen del artefacto publicado ni invalida el digest ya verificado. El job
Jenkins productivo de OJS todavía no ha sido creado/configurado ni se ha
demostrado que haya ejecutado este Jenkinsfile.

La implementación futura debe partir del artefacto y contrato reales:
namespace `encit/revista`, versión OJS `3.5.0-6`, y promoción del mismo
digest desde TEST hasta PROD. No se debe reconstruir en PROD ni sustituir el
namespace por `encit/ojs` sin una publicación y validación explícitas.

**Estado de PROD:** la imagen fue descargada y su ID/digest verificados; no
se iniciaron contenedores OJS/MariaDB y la aplicación no está desplegada.


### Aclaración sobre la fuente de código del build

La evidencia de la imagen publicada identifica como fuente de la construcción
el repositorio de aplicación Gitea `encit/revista`, rama
`feature/ojs-3.5-dockerfile`, commit `c8ffebc`. La construcción utilizó
los archivos `Dockerfile` y `docker/php/encit-ojs.ini` de ese checkout.
El repositorio maestro `encit/encit-infrastructure` también contiene
`repos/revista/image/Dockerfile`, pero no se ha demostrado que sea idéntico
al Dockerfile usado para generar el digest publicado.

En consecuencia, el pipeline alojado en el repositorio maestro debe realizar
un checkout explícito y trazable de `encit/revista` y construir desde el
repositorio de aplicación. No basta con usar el Dockerfile homónimo que está
dentro del repositorio maestro. Antes de habilitar releases debe acordarse
qué rama o tag del repositorio de aplicación constituye una fuente liberable;
el commit histórico `c8ffebc` documenta el origen del artefacto validado,
pero no convierte por sí solo una rama `feature/*` en rama de producción.


## 16. Política de integración y construcción desde main (2-dic-2026)

Se acuerda que el pipeline de OJS **sólo podrá construir imágenes desde la rama
`main` del repositorio de aplicación Gitea `encit/revista`**. La implementación
actual en `feature/ojs-3.5-dockerfile` no se considera fuente liberable hasta
integrarse mediante el flujo de revisión y aprobación de Gitea.

### Evidencia de ramas inspeccionada

En la actualización remota del 2-dic-2026 se observaron estas referencias:

| Rama | Commit | Estado |
|---|---|---|
| `main` | `9d1f0ceefd44e2d04d3cc1a529ca616038ab1277` | Sólo commit inicial documental; aún no contiene la implementación Docker de OJS |
| `feature/ojs-3.5-dockerfile` | `5ecf8c12f2272ebb632bce9e023fedba99ccc55f` | Contiene la implementación y dos commits posteriores a main |

El historial confirma que `c8ffebc` es antecesor de `5ecf8c1`. El commit
`5ecf8c1` agrega `docker/php/encit-ojs.ini` y modifica el `Dockerfile` para:
reconocer `X-Forwarded-Proto: https` en Apache y copiar los límites PHP a la
imagen. El archivo INI fija carga de archivos en 64M, POST en 80M, memoria en
256M, tiempos de ejecución/entrada en 120 segundos y hasta 20 archivos.

La imagen ya publicada
`git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6`, digest
`sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`,
se construyó desde el commit anterior `c8ffebc`. No debe afirmarse que contiene
los cambios incorporados después en `5ecf8c1`.

### Contrato de construcción acordado

1. El Jenkinsfile versionado en `encit/encit-infrastructure` realizará checkout
   explícito del repositorio de aplicación `encit/revista`, rama `main`.
2. La etapa de build sólo se habilitará para esa fuente. No se aceptarán ramas
   `feature/*`, `release/*`, parámetros de rama ni commits arbitrarios como
   origen de una imagen liberable.
3. La integración de la implementación actual a `main` deberá realizarse
   mediante revisión y aprobación en Gitea, fuera del pipeline de publicación.
4. Antes de construir, Jenkins verificará el SHA completo del checkout, la
   presencia de `Dockerfile` y `docker/php/encit-ojs.ini`, y la versión
   esperada OJS 3.5.0-6. Si `main` no satisface el contrato, el pipeline
   fallará de forma cerrada: sin build, push ni despliegue.
5. La imagen construida se identificará por el SHA del commit fuente y su
   digest OCI. DEV, TEST y PROD deberán promover el mismo artefacto; PROD no
   reconstruirá la imagen.
6. Las validaciones de Pull Request pueden ejecutarse sin publicar imágenes ni
   utilizar credenciales de Registry o despliegue. La política main-only aplica
   a la construcción/publicación de artefactos liberables.

### Bloqueos de despliegue conocidos

En la inspección inicial, los Compose de DEV y TEST declaraban
`git.infra.encit.unam.mx/encit/ojs:3.5.0-5`, incompatible con el artefacto
validado en `encit/revista` para OJS 3.5.0-6. La alineación de esos cuatro
archivos se autorizó posteriormente y su preparación local queda registrada
en la sección 17. Las etapas de despliegue continúan bloqueadas hasta que los
cambios se publiquen en Gitea, se revise el contrato completo y se valide la
referencia de imagen definitiva.

La fuente operativa de Jenkins sigue siendo el repositorio Gitea
`encit/encit-infrastructure`; el repositorio GitHub de este PR conserva la
documentación y evidencias. Los cambios documentales no modifican ni publican
los repositorios Gitea.

**Estado al registrar esta decisión:** no se ha integrado la rama feature a
`main`; no se ha creado/configurado el job Jenkins de OJS; no se ha ejecutado
este pipeline ni se han desplegado servicios. La implementación del Jenkinsfile
y los manifiestos sigue pendiente de los cambios autorizados y de resolver los
bloqueos anteriores.


## 17. Alineación del contrato de imagen en DEV y TEST (2-dic-2026)

Se autorizó alinear los dos Compose de DEV/TEST y sus plantillas
`.env.example` con el namespace real del artefacto OJS 3.5.0-6. La fuente
operativa se actualizó primero desde Gitea `main` y se verificó que el
checkout local estuviera limpio antes de preparar los cambios.

### Fuente y archivos de entrada

Repositorio Gitea: `encit/encit-infrastructure`  
Rama: `main`  
HEAD remoto y `FETCH_HEAD` verificados:  
`a75ab4ed642f7c890098356790ad822661c37ec5`

SHA-256 de los cuatro archivos antes de la modificación:

| Archivo | SHA-256 inicial |
|---|---|
| `repos/revista/deploy/development/docker-compose.yml` | `63484c1e2ea7f8e278c43d8a54e2eb799d4a9fe75ae74cdcdb974bc63abced35` |
| `repos/revista/deploy/development/.env.example` | `f149d7fc6e789670dbea28478f4beb5d45547f29a527f67a0c57675319e5d5f9` |
| `repos/revista/deploy/testing/docker-compose.yml` | `3947ccf6d082f543cb145a2d0c054e0c09f0e6dec18e5f9be12250e52e5eb4e7` |
| `repos/revista/deploy/testing/.env.example` | `15455a47ae9c8e9eba3750a5ea71200ccf94f3978c8f1176749fbc941401ffe4` |

### Contrato preparado

- Los servicios `web`, `worker` y `scheduler` de ambos Compose usan
  `${OJS_IMAGE:?Define OJS_IMAGE con una referencia validada}`.
- Se elimina la composición de imagen mediante `REGISTRY` + `IMAGE_TAG`.
- Las plantillas DEV y TEST declaran `OJS_IMAGE` con el namespace
  `git.infra.encit.unam.mx/encit/revista` y la versión OJS `3.5.0-6`.
- El sufijo `REPLACE_WITH_TESTED_TAG` es deliberadamente un placeholder:
  debe sustituirse por una etiqueta realmente publicada y validada. Para una
  liberación inmutable se puede proporcionar una referencia por digest OCI
  (`repositorio@sha256:...`).
- Se conservaron las diferencias de entorno: nombres Compose, URL pública,
  alias de red, rutas persistentes, sandbox, SMTP y parámetros MariaDB.
- No se modificaron el Compose ni la plantilla de PROD en esta alineación.

### SHA-256 de los archivos preparados localmente

| Archivo | SHA-256 resultante |
|---|---|
| `repos/revista/deploy/development/docker-compose.yml` | `772c32b64609764cd4f58e9dcf1989c9bb566af52be0c5195062206282b1109a` |
| `repos/revista/deploy/development/.env.example` | `32de26e098aa38613ff2c84df385f16f4b4ec2dd4ca8fb0d383de829d5cf7e12` |
| `repos/revista/deploy/testing/docker-compose.yml` | `95643527bd9b6689fe5d09bc5598fce9c7b680739a1d11ffd4a12c10a0314d5b` |
| `repos/revista/deploy/testing/.env.example` | `61049c5d40a699bad698c275963f7786c8f40e198b6f8caef440343ef240694f` |

### Validaciones realizadas

- `docker compose config --quiet` con la plantilla `.env.example` de DEV:
  correcto.
- `docker compose config --quiet` con la plantilla `.env.example` de TEST:
  correcto.
- `git diff --check`: correcto.
- Diff revisado: sólo se sustituyó la referencia de imagen en los tres
  servicios de aplicación de cada Compose y las dos variables de imagen de
  cada plantilla.
- El HEAD local permaneció en
  `a75ab4ed642f7c890098356790ad822661c37ec5`; los cuatro archivos quedaron
  modificados y sin commit.

### Estado y límites

Esta evidencia corresponde a una **preparación local en el checkout de
`pruebas`**, no a una publicación en Gitea. No se ha hecho commit ni push,
no se han iniciado servicios y no se ha desplegado DEV, TEST ni PROD. Tampoco
se ha comprobado mediante pull que la etiqueta placeholder exista en el
Registry. Antes de habilitar despliegues se deberá sustituirla por una
referencia publicada y verificada, publicar los cambios autorizados en
Gitea y validar la configuración efectiva con el archivo `.env` real
protegido (sin mostrar ni registrar sus secretos).


## 18. Publicación de la alineación DEV/TEST en Gitea (2-dic-2026)

Se completó la publicación de los cuatro archivos autorizados en el repositorio operativo Gitea `encit/encit-infrastructure`, rama `main`.

### Commit publicado

- Commit: `38537b1fe16d2416c596c72e16f16ef9b81d4992`
- Asunto: `Align OJS DEV and TEST image references`
- Rama: `main`
- La operación avanzó desde `a75ab4ed642f7c890098356790ad822661c37ec5` hasta el commit indicado.
- El push terminó correctamente y la verificación posterior confirmó que el HEAD remoto coincide con el HEAD local.
- El árbol de trabajo quedó limpio.

### Archivos publicados y SHA-256

| Archivo | SHA-256 |
|---|---|
| `repos/revista/deploy/development/docker-compose.yml` | `772c32b64609764cd4f58e9dcf1989c9bb566af52be0c5195062206282b1109a` |
| `repos/revista/deploy/development/.env.example` | `32de26e098aa38613ff2c84df385f16f4b4ec2dd4ca8fb0d383de829d5cf7e12` |
| `repos/revista/deploy/testing/docker-compose.yml` | `95643527bd9b6689fe5d09bc5598fce9c7b680739a1d11ffd4a12c10a0314d5b` |
| `repos/revista/deploy/testing/.env.example` | `61049c5d40a699bad698c275963f7786c8f40e198b6f8caef440343ef240694f` |

### Validación y alcance

- Las dos validaciones `docker compose config --quiet` (DEV y TEST) finalizaron correctamente antes del commit.
- `git diff --check` y `git diff --cached --check` finalizaron correctamente.
- El commit contiene exactamente los cuatro archivos indicados: 8 inserciones y 10 eliminaciones.
- No se modificaron archivos de PROD ni el Jenkinsfile.
- No se iniciaron contenedores, no se ejecutaron despliegues y no se alteraron servicios.
- El valor `REPLACE_WITH_TESTED_TAG` sigue siendo un placeholder; no representa una etiqueta verificada en el Registry. No debe desplegarse hasta sustituirlo por una referencia real validada, preferentemente por digest OCI.

Esta publicación sustituye el estado de “preparación sólo local” descrito en la sección 17. La sección 17 conserva la evidencia histórica de preparación y validación previa al commit.


## 19. Preparación local del pipeline main-only y Compose PROD (2-dic-2026)

Se prepararon localmente tres archivos del repositorio operativo Gitea `encit/encit-infrastructure`, rama `main`, a partir del commit remoto verificado `38537b1fe16d2416c596c72e16f16ef9b81d4992`. El checkout independiente utilizado en el host TEST fue `/home/administrador/repos/encit-infrastructure`. Antes de escribir se ejecutó `git fetch origin main`, se confirmó que HEAD local coincidía con el HEAD remoto y se verificaron los SHA-256 originales de los tres archivos.

### Cambios preparados

**`repos/revista/ci/Jenkinsfile`**

- Sustituye el pipeline multirrama anterior (OJS 3.5.0-5, build desde el Dockerfile del repositorio maestro y despliegues SSH a hosts/rutas anteriores).
- Exige que el job se ejecute con `BRANCH_NAME=main`; cualquier otra rama termina con error.
- Hace checkout explícito de `https://git.infra.encit.unam.mx/encit/revista.git`, rama `main`, y registra el SHA completo del commit fuente.
- Comprueba la presencia de `Dockerfile` y `docker/php/encit-ojs.ini`, así como el argumento `OJS_VERSION=3.5.0-6`. Si el contrato no existe en `main`, el pipeline falla antes de construir o publicar.
- Construye la imagen desde el checkout de aplicación, ejecuta pruebas básicas de imagen, publica una etiqueta con el SHA completo del commit y registra el digest OCI.
- Elimina las etapas de despliegue DEV/TEST/PROD y la aprobación/despliegue SSH del pipeline anterior. No incluye limpieza global `docker image prune`.

**`repos/revista/deploy/production/docker-compose.yml`**

- Fija MariaDB en `11.8.9`.
- Usa `OJS_IMAGE` como referencia de imagen y exige las variables críticas mediante interpolación obligatoria.
- Monta `config.inc.php` como sólo lectura.
- Mantiene web conectada a la red interna y a `encit_prod_edge`; worker y scheduler quedan únicamente en `ojs_internal`.
- Conserva los volúmenes persistentes de configuración, archivos, public y cache.

**`repos/revista/deploy/production/.env.example`**

- Actualiza la URL pública a `https://xitle.encit.unam.mx`.
- Sustituye `REGISTRY` + `IMAGE_TAG` por `OJS_IMAGE`, con placeholder deliberado para una referencia OJS 3.5.0-6 que deberá verificarse antes del despliegue.
- Ubica `files` y `public` en `/data/encit/data/revista/prod`; conserva MariaDB, config y cache bajo `/srv/encit/data/revista/prod`.
- No contiene secretos reales.

### SHA-256 de los archivos preparados

| Archivo | SHA-256 inicial | SHA-256 resultante |
|---|---|---|
| `repos/revista/ci/Jenkinsfile` | `d28761a22b9c8b66f89e815d2ba57db5e5a52484c0a09f814fc4051b2b8e8f14` | `5d1c2f284e670c8c87c380ce9c0dc3d767738469918c68c6c49431e626f6df59` |
| `repos/revista/deploy/production/docker-compose.yml` | `099b61bb57c18e5bf5abe516f64416bcbe314100341252822862b937bb36cfab` | `46a31a9f6fbda8e58867918b898f870b2a0670b81ef11ed0b2a73ea16a5ceee9` |
| `repos/revista/deploy/production/.env.example` | `b038739db0d45bc43505966ea928a60922b27f12bb353a52e775ad35f0b489cd` | `37163b3814cf4bafb3864039ae0e1a7e6385698c9b533fd9b96dbe568c5eb04e` |

### Validaciones realizadas

- HEAD local y remoto de Gitea `main` coincidieron en `38537b1fe16d2416c596c72e16f16ef9b81d4992` antes de la preparación.
- `docker compose --env-file repos/revista/deploy/production/.env.example -f repos/revista/deploy/production/docker-compose.yml config --quiet`: correcto.
- `git diff --check`: correcto.
- La expresión regular del Jenkinsfile para OJS 3.5.0-6 se corrigió y se verificó en el archivo.
- Se comprobó que el Dockerfile del checkout local `/srv/encit/apps/revista/dev` declara `ARG OJS_VERSION=3.5.0-6`. Esta comprobación no demuestra que el mismo contrato ya esté integrado en la rama `main` del repositorio de aplicación.
- No se encontró `groovy` ni `jenkins-cli` en el host; no se ejecutó validación del Jenkinsfile mediante el parser de Jenkins.

### Estado, dependencias y límites

Los tres archivos aparecen modificados localmente y sin commit en el checkout de Gitea. No se ha hecho commit ni push a Gitea, no se ha creado/configurado el job Jenkins, no se han ejecutado builds ni publicado imágenes, y no se han iniciado contenedores ni desplegado servicios.

La rama `main` del repositorio de aplicación `encit/revista` se había verificado previamente en `9d1f0ceefd44e2d04d3cc1a529ca616038ab1277`, que aún no contiene la implementación Docker. Por tanto, el nuevo pipeline debe fallar de forma cerrada en la validación de contrato hasta que la implementación se integre a `main` mediante revisión y aprobación.

Antes de habilitar el job se debe validar el Jenkinsfile con Jenkins, comprobar que el job expone `BRANCH_NAME`, verificar tipo/alcance de las credenciales `gitea-jenkins-token` y `gitea-registry`, y confirmar permisos mínimos de checkout y publicación. El placeholder `REPLACE_WITH_TESTED_TAG` de PROD no es una referencia descargable validada y debe sustituirse por una referencia real, preferentemente por digest OCI.

Esta sección registra una preparación local y sus verificaciones; **no representa publicación en Gitea ni despliegue**. La documentación se mantiene en este PR de GitHub, que no sincroniza automáticamente los archivos operativos de Gitea.


## 20. Inspección de Jenkins y bloqueo de validación autenticada (2-dic-2026)

Se inspeccionó el servicio Jenkins existente en el host TEST sin modificar su configuración ni ejecutar pipelines.

### Estado del servicio y plugins

- Contenedor: `encit-control-platform-jenkins-1`.
- Imagen reportada: `encit-control-platform-jenkins`.
- Estado: `Up 6 days`.
- Proyecto Compose: `encit-control-platform`; servicio: `jenkins`.
- Endpoint local `http://127.0.0.1:8080/login`: HTTP 200.
- Plugins presentes y versiones observadas:
  - `pipeline-model-definition`: `2.2293.v6e7193cec599`.
  - `git`: `5.11.0`.
  - `credentials-binding`: `728.v902a_273b_8947`.
  - `workflow-multibranch`: `842.v3a_b_59b_57e6`.

La presencia de estos plugins cubre los componentes requeridos por el diseño del Jenkinsfile Declarative, checkout Git, binding de credenciales y soporte Multibranch. Esta inspección no demuestra que exista un job OJS configurado ni que sus credenciales estén creadas, tengan el tipo esperado o dispongan de permisos suficientes.

### Intento inicial de validación y actualización de autenticación

Se copió temporalmente el Jenkinsfile preparado a `/tmp/encit-Jenkinsfile` dentro del contenedor Jenkins. El primer intento de obtener el crumb CSRF sin autenticación respondió HTTP 403 e identificó al solicitante como `anonymous`, sin permiso `hudson.model.Hudson.Read` (implicado por `GenericRead`). No se envió POST en ese intento.

Posteriormente se confirmó que la cuenta Jenkins `administrador` puede autenticarse: una consulta interactiva a `/api/json` respondió HTTP 200. Una consulta independiente a `/crumbIssuer/api/json`, también con autenticación interactiva, respondió HTTP 200.

En los intentos combinados de validación, la obtención del crumb llegó a funcionar en algunas ejecuciones, pero la petición posterior al endpoint `/pipeline-model-converter/validate` terminó en HTTP 401. En la última ejecución, la llamada a `curl` desde un subproceso Python no solicitó credenciales y devolvió 401. Por tanto, todavía no está demostrado que la autenticación Basic/API token se esté transmitiendo correctamente en la petición POST. Una ejecución anterior falló antes por no encontrar el archivo de encabezado CSRF y produjo HTTP 000; ese resultado tampoco constituye una validación.

El archivo `/tmp/encit-Jenkinsfile` fue comprobado con `test -s` y se confirmó que **sigue presente** en el contenedor. No se ha obtenido una respuesta satisfactoria del validador Declarative.

### Estado de validación y acciones pendientes

- Jenkins está activo; `/api/json` y `/crumbIssuer/api/json` responden HTTP 200 cuando se ejecutan como solicitudes independientes con autenticación interactiva de `administrador`.
- En la prueba aislada más reciente, una solicitud directa con `curl --user administrador` a `/crumbIssuer/api/json` volvió a responder `CRUMB: HTTP 200`. Esto confirma que la autenticación interactiva funciona para el GET aislado; todavía no valida la petición POST.
- Se guardó correctamente el cookie jar (`COOKIE_JAR: OK`) y el JSON del crumb. Sin embargo, el POST a `/pipeline-model-converter/validate` respondió HTTP 401 y `curl` no solicitó credenciales en esa ejecución. La validación declarativa sigue pendiente; no se modificó Jenkins ni se ejecutó el pipeline.
- La comprobación independiente de identidad mediante `GET /whoAmI/api/json` con `--user administrador` respondió HTTP 200. Por tanto, la autenticación básica funciona en GET independiente, pero todavía no se ha aislado por qué el POST del validador devuelve 401. No se ha ejecutado el pipeline.
- Una prueba independiente de POST autenticado (`POST /pipeline-model-converter/validate`) con `--user administrador`, sin cookie ni crumb, respondió HTTP 200. Esto demuestra que la autenticación básica también funciona en POST; el 401 anterior está asociado a la combinación de cookie/crumb utilizada o a cómo se ejecutó esa solicitud. La validación del Jenkinsfile real sigue pendiente.
- Los cuatro plugins requeridos están presentes con las versiones indicadas.
- En un intento posterior, el bloque combinado volvió a detenerse durante la obtención de `/crumbIssuer/api/json` con HTTP 401; no llegó al endpoint `/pipeline-model-converter/validate`. La salida de terminal mostró además texto de comandos pegado/intercalado, por lo que la integridad de la entrada interactiva debe comprobarse antes de atribuir el fallo exclusivamente a Jenkins.
- La validación sintáctica/Declarative del Jenkinsfile por el motor Jenkins sigue **pendiente**: no hay respuesta del parser ni una petición POST autenticada completada.
- El archivo temporal del Jenkinsfile está presente en `/tmp/encit-Jenkinsfile`.
- El siguiente diagnóstico debe resolver la reutilización de autenticación/API token en la petición POST y conservar el flujo CSRF normal; no se debe desactivar CSRF ni eludir la autenticación.
- No se creó ni modificó ningún usuario, permiso, credencial o job.
- No se ejecutó el pipeline, no se hizo build/push y no se desplegaron servicios.

El checkout operativo Gitea permanece en la rama `main`, HEAD `38537b1fe16d2416c596c72e16f16ef9b81d4992`, con los tres archivos de la sección 19 modificados localmente y sin commit. Sus SHA-256 resultantes permanecen: Jenkinsfile `5d1c2f284e670c8c87c380ce9c0dc3d767738469918c68c6c49431e626f6df59`; Compose PROD `46a31a9f6fbda8e58867918b898f870b2a0670b81ef11ed0b2a73ea16a5ceee9`; `.env.example` PROD `37163b3814cf4bafb3864039ae0e1a7e6385698c9b533fd9b96dbe568c5eb04e`.


## 21. Resultado de validación del Jenkinsfile y decisión de detener pruebas repetitivas (2-dic-2026)

Se completaron pruebas aisladas de autenticación contra Jenkins y se intentó validar el Jenkinsfile real mediante `/pipeline-model-converter/validate`.

### Evidencia adicional

- La solicitud autenticada `GET /whoAmI/api/json` con `--user administrador` respondió HTTP 200.
- La solicitud autenticada `POST /pipeline-model-converter/validate` con un Jenkinsfile mínimo en línea (`println("test")`), sin cookie ni crumb, respondió HTTP 200.
- Al repetir el POST con el Jenkinsfile real cargado desde `/tmp/encit-Jenkinsfile`, la respuesta fue HTTP 401. En ese intento `curl` no solicitó credenciales.
- El archivo temporal del Jenkinsfile real había sido comprobado previamente con `test -s`; no hay evidencia de que se haya perdido.
- La prueba del POST mínimo confirma que el endpoint acepta una solicitud POST autenticada en esta sesión. No demuestra que el cuerpo multipart cargado desde archivo sea aceptado ni que el Jenkinsfile real haya sido analizado.

### Conclusión y decisión operativa

La validación del Jenkinsfile real **no está completada**. La diferencia observada entre el POST mínimo (HTTP 200) y el POST con archivo (HTTP 401) no permite concluir que exista un error de sintaxis Groovy/Declarative: el rechazo ocurre como error HTTP de autenticación y no se obtuvo respuesta del parser.

Se detienen las repeticiones de bloques largos y pruebas equivalentes de autenticación que no aportan evidencia nueva. No se debe seguir alternando cookie/crumb ni repetir el mismo POST sin una hipótesis concreta y un cambio aislado en la solicitud. La siguiente acción, si se retoma, será inspeccionar de forma controlada el código HTTP, encabezados de respuesta y formato de transferencia del archivo, sin revelar credenciales, cookies ni crumb; alternativamente, usar un mecanismo de validación local con el parser compatible con la versión de Jenkins.

### Alcance y seguridad

- No se desactivó CSRF ni se eludió autenticación.
- No se modificaron usuarios, permisos, credenciales, plugins, configuración ni jobs de Jenkins.
- No se ejecutó el pipeline ni se construyó/publicó imagen alguna.
- No se desplegó ni inició ningún servicio OJS/MariaDB.
- La validación sintáctica/Declarative del Jenkinsfile real queda pendiente.


## 22. Revisión estática del Jenkinsfile fuera de Jenkins (2-dic-2026)

Por decisión operativa se descartan nuevas validaciones desde la consola, API o endpoints de Jenkins. La revisión continúa únicamente sobre el código y la evidencia ya disponible, sin invocar Jenkins ni ejecutar el pipeline.

### Hallazgo confirmado por inspección de los archivos

El smoke test del Jenkinsfile preparado comprueba:

```sh
test -d /var/www/ojs-files
```

Sin embargo, el Dockerfile de la aplicación crea el directorio persistente de archivos en:

```text
/var/ojs-files
```

Las rutas no coinciden. Por ello, la etapa `Image smoke tests` fallaría en esa comprobación aun cuando la imagen se construyera correctamente. La prueba debe apuntar a `/var/ojs-files`, que es la ruta creada por el Dockerfile. Este hallazgo es una revisión estática; no se ejecutó el contenedor para reproducirlo.

### Dependencias y condiciones que siguen sin verificarse

- El guard `env.BRANCH_NAME == 'main'` requiere que el job exponga `BRANCH_NAME`, como sucede en un job Multibranch. No se ha configurado ni inspeccionado un job OJS; no debe suponerse que una tarea Pipeline convencional desde SCM proporciona esa variable.
- Los IDs `gitea-jenkins-token` y `gitea-registry` aparecen en el Jenkinsfile, pero no se ha comprobado la existencia, tipo, alcance ni permisos de esas credenciales. No se consultará Jenkins para verificarlos por decisión del usuario.
- La rama `main` del repositorio Gitea `encit/revista` se verificó previamente en `9d1f0ceefd44e2d04d3cc1a529ca616038ab1277`, sin la implementación Docker. El pipeline debe detenerse en `Validate application contract` hasta que el Dockerfile y el INI se integren a `main` mediante revisión.
- El plugin Declarative Pipeline, Git, Credentials Binding y Multibranch estaban instalados según la inspección anterior. La presencia de plugins no equivale a validar la sintaxis del Jenkinsfile ni a confirmar la configuración del job.

### Estado de la revisión

- Se identificó una discrepancia concreta de ruta en el smoke test.
- No se ha aplicado todavía la corrección en el checkout operativo Gitea.
- No se ha ejecutado Groovy, el parser de Jenkins ni el pipeline.
- No se ha llamado a la consola/API de Jenkins para continuar esta revisión.
- No se han creado jobs ni cambiado credenciales, usuarios, permisos o configuración.
- No se ha construido ni publicado imagen alguna, ni se ha desplegado OJS.

**Siguiente paso documental y de código:** corregir la ruta del smoke test en el Jenkinsfile local del repositorio operativo Gitea, después de verificar su rama, HEAD, estado y SHA actual. La corrección requiere autorización específica para editar ese archivo; su publicación requiere autorización separada. La validación completa del parser queda pendiente y no se afirmará como superada.


## 23. Corrección de la ruta de archivos en el smoke test (2-dic-2026)

Se actualizó únicamente la ruta comprobada por la etapa `Image smoke tests` del Jenkinsfile local del repositorio operativo Gitea `encit/encit-infrastructure`.

- Antes: `test -d /var/www/ojs-files`.
- Después: `test -d /var/ojs-files`.
- Motivo: el Dockerfile de OJS crea `/var/ojs-files`; la ruta anterior no correspondía al volumen/directorio definido por la imagen.
- SHA-256 del Jenkinsfile después de la corrección: `648fd8465c725ff5ef8cb199999c331934c03176a6ee56daf3b4c64f740e894e`.

### Verificaciones realizadas

- Se ejecutó `git fetch origin main` y se confirmó que HEAD local y remoto coinciden en `38537b1fe16d2416c596c72e16f16ef9b81d4992).
- Antes de editar, el Jenkinsfile coincidía con el SHA esperado `5d1c2f284e670c8c87c380ce9c0dc3d767738469918c68c6c49431e626f6df59`.
- La sustitución se condicionó a que la ruta anterior apareciera exactamente una vez.
- La inspección posterior confirmó `test -d /var/ojs-files`.
- `git diff --check` terminó sin reportar errores.
- El checkout conserva tres archivos modificados: Jenkinsfile, Compose de producción y `.env.example` de producción. No se hizo commit ni push.

Esta corrección no valida la sintaxis Declarative/Groovy ni ejecuta el pipeline. No se realizaron nuevas pruebas en Jenkins, no se creó/configuró ningún job, no se modificaron credenciales y no se construyó/publicó/desplegó ninguna imagen. Los tres archivos operativos continúan únicamente en el checkout local de Gitea y no se han publicado en el repositorio operativo.


## 24. Revisión funcional estática del Jenkinsfile (2-dic-2026)

Se revisó el Jenkinsfile local de `encit/encit-infrastructure` después de corregir la ruta del smoke test. La revisión no invocó Jenkins, su API, consola ni parser remoto.

### Elementos coherentes en la definición revisada

- El pipeline usa sintaxis estructural Declarative (`pipeline`, `agent`, `options`, `environment`, `stages`, `steps`).
- El checkout de la aplicación solicita explícitamente la rama `main` de `encit/revista` y registra el SHA obtenido.
- El contrato de aplicación exige Dockerfile, INI y `OJS_VERSION=3.5.0-6` antes de construir.
- La construcción usa el contexto del checkout de la aplicación, no el contexto del repositorio de infraestructura.
- El smoke test comprueba PHP, la plantilla de configuración y el directorio correcto `/var/ojs-files`.
- La publicación se realiza con una etiqueta basada en el SHA de aplicación y se intenta recuperar la imagen publicada antes de consultar su digest.
- No hay etapas de despliegue DEV/TEST/PROD en esta versión.

Esta revisión es estática: no demuestra que el Jenkinsfile compile con la versión de Declarative Pipeline instalada ni que los pasos puedan ejecutarse correctamente en el agente.

### Riesgos y dependencias pendientes

1. **Tipo de job:** el guard depende de `BRANCH_NAME`, variable propia del contexto Multibranch. El diseño requiere configurar el pipeline como Multibranch y confirmar que la rama de infraestructura que contiene el Jenkinsfile se identifica como `main`. No se ha comprobado la configuración real de ningún job.
2. **Agente Docker:** `agent any` permite asignar el trabajo a cualquier agente elegible. Las etapas requieren CLI Docker y acceso al daemon/Engine, además de permisos para construir, ejecutar, autenticar y publicar imágenes. Debe restringirse a un agente etiquetado y preparado si no todos cumplen el contrato. La disponibilidad de Docker CLI en la imagen Jenkins no demuestra por sí sola conectividad al daemon.
3. **Credenciales:** `gitea-jenkins-token` y `gitea-registry` deben existir con tipos compatibles y permisos mínimos para lectura del repositorio y publicación en el paquete de imagen. Su existencia y alcance siguen sin verificarse.
4. **Almacenamiento de autenticación Docker:** `docker login` usa el directorio de configuración predeterminado del usuario del agente. Conviene aislar `DOCKER_CONFIG` en un directorio temporal y eliminarlo en un bloque de limpieza, para evitar que el token quede persistido en el workspace o en el home del agente.
5. **Inmutabilidad de etiqueta:** el tag `$APP_COMMIT` identifica el commit, pero no es intrínsecamente inmutable si el Registry permite sobrescribir tags. La referencia OCI por digest sí identifica el contenido; la política de inmutabilidad del Registry no se ha verificado.
6. **Selección del digest:** `RepoDigests[0]` asume que el primer elemento corresponde al repositorio esperado. Es más robusto seleccionar y validar explícitamente el elemento que comienza por `$IMAGE@`.
7. **Persistencia de trazabilidad:** el digest se asigna a `IMAGE_DIGEST` y se imprime en el log, pero no se publica como artefacto/metadata consumible por una promoción posterior. No existe en esta versión una etapa de promoción ni despliegue.

### Resultado de validación

- La ruta incorrecta del smoke test ya fue corregida y el diff no reportó errores de whitespace.
- No se encontró en la evidencia disponible una ejecución de Groovy/Declarative parser local; la sintaxis no puede declararse validada por parser.
- No se ejecutó el pipeline ni se hicieron nuevas pruebas en Jenkins.
- No se configuró job, agente, credenciales ni Registry.
- No se construyó, publicó ni desplegó una imagen.

**Conclusión:** el Jenkinsfile tiene una estructura Declarative reconocible y el flujo principal es coherente con construir desde `main`, pero aún no está listo para declararse validado/operativo. Antes de habilitarlo deben resolverse las dependencias de job/agente/credenciales y endurecer la gestión del login y la selección/persistencia del digest. Cualquier modificación adicional del Jenkinsfile operativo requiere revisar de nuevo su estado y SHA antes de editarlo.


## 25. Endurecimiento del Jenkinsfile: agente Docker y digest OCI (2-dic-2026)

Se modificó el Jenkinsfile únicamente en el checkout local de Gitea `encit/encit-infrastructure`, después de comprobar que el checkout estaba en `main`, que HEAD local coincidía con `origin/main` en `38537b1fe16d2416c596c72e16f16ef9b81d4992` y que el SHA anterior del archivo era `648fd8465c725ff5ef8cb199999c331934c03176a6ee56daf3b4c64f740e894e`.

### Cambios observados en el archivo resultante

- Se añadió la etapa `Verify Docker-capable agent`, que comprueba la existencia de Docker CLI y la respuesta de `docker info` antes del checkout/build.
- Se renombró la etapa de publicación para describir que publica un tag basado en commit y registra el digest, sin afirmar que el tag sea inmutable.
- La autenticación del Registry usa un directorio `DOCKER_CONFIG` temporal con permisos restringidos y limpieza mediante `trap` al terminar el shell.
- La salida de inspección se recorre para seleccionar el RepoDigest que comienza exactamente con el nombre de imagen configurado, en vez de usar ciegamente `RepoDigests[0]`.
- Se valida que el digest tenga el repositorio esperado `git.infra.encit.unam.mx/encit/revista` y formato SHA-256.
- Se conserva el guard `BRANCH_NAME == 'main'`, el checkout explícito de `encit/revista:main`, las pruebas de humo y la ausencia de etapas de despliegue.

### Resultado reportado de la inspección posterior

- SHA-256 del Jenkinsfile: `9dbad8c470e44f0246e3d307ec5cf59848009894195078c32cb2028e95bcdd4f`.
- El listado de etapas y controles mostró la nueva etapa de preflight, el `DOCKER_CONFIG` temporal, la selección de `RepoDigests` y la ruta corregida `/var/ojs-files`.
- El diff mostrado termina con los bloques de cierre de `stages` y `pipeline`.
- `git diff --check` no reportó errores.
- El checkout sigue mostrando exactamente tres archivos modificados: Jenkinsfile, Compose de producción y `.env.example` de producción.

### Limitaciones y decisión

No hay `groovy` ni `java` instalados en el host y no hay imagen Groovy local. La validación del listado se interrumpió por un patrón de `grep` mal escapado (`Unmatched ( or \\(`); posteriormente el usuario compartió el diff y la inspección del Jenkinsfile, no un resultado de compilación. Por tanto:

- Se considera revisada la estructura y coherencia estática del archivo, no validada por parser.
- No se ejecutó Jenkins ni se hicieron nuevas pruebas contra su consola/API.
- No se instaló software ni se descargaron imágenes de herramientas.
- No se ejecutó Docker build, Docker run, login, push ni pull como parte de esta revisión.
- No se creó ni configuró job, agente o credenciales.
- No se hizo commit ni push al repositorio operativo Gitea; los tres archivos continúan modificados sólo en el checkout local.

El preflight `docker info` detectará un agente sin daemon accesible cuando se ejecute el pipeline, pero no sustituye la configuración de una etiqueta de agente dedicada. La configuración Multibranch y las credenciales siguen pendientes de verificación.

## 26. Corrección y validación del almacenamiento persistente OJS en Compose PROD (2-dic-2026)

Se identificó y corrigió una discrepancia entre la ruta de archivos configurada por OJS y el destino del volumen persistente en el Compose de producción.

### Evidencia y corrección

- El Dockerfile de la aplicación, en el commit Gitea `5ecf8c12f2272ebb632bce9e023fedba99ccc55f`, crea y prepara `/var/ojs-files`.
- El generador `deploy/scripts/generate-config.sh` establece `files_dir = "/var/ojs-files"`.
- El Compose PROD montaba inicialmente `OJS_FILES_DIR` en `/var/www/ojs-files`, ruta que no coincidía con el contrato de la imagen ni con la configuración generada.
- Se cambió exclusivamente el destino del montaje a `/var/ojs-files`; la ruta del host se mantiene en `/data/encit/data/revista/prod/files`.
- El volumen de `config.inc.php` se mantiene como sólo lectura (`:ro`).

### Validación del modelo Compose

Con `docker compose --env-file repos/revista/deploy/production/.env.example -f repos/revista/deploy/production/docker-compose.yml config --quiet` se obtuvo resultado correcto. Además, se exportó el modelo resuelto a JSON y se comprobaron estas condiciones:

- `web`, `worker` y `scheduler` usan la misma referencia de imagen.
- Los tres servicios montan los archivos OJS en `/var/ojs-files`.
- Los tres montan `config.inc.php` en `/var/www/html/config.inc.php` como sólo lectura.
- Sólo `web` está conectado a la red externa `encit_prod_edge`; `worker` y `scheduler` permanecen únicamente en la red interna.
- La comprobación terminó con `Modelo Compose validado.` y `git diff --check` no reportó errores.

SHA-256 observados en el checkout local Gitea después de la corrección/validación:

- `repos/revista/deploy/production/docker-compose.yml`: `f0bbf9e79b597a36a2d176e09f9f73eeefdb1c60ccf619bedac636badb8cb22b`.
- `repos/revista/deploy/production/.env.example`: `37163b3814cf4bafb3864039ae0e1a7e6385698c9b533fd9b96dbe568c5eb04e`.
- `repos/revista/ci/Jenkinsfile`: `9dbad8c470e44f0246e3d307ec5cf59848009894195078c32cb2028e95bcdd4f`.

### Alcance y pendientes

La validación confirma la sintaxis y la estructura del modelo Compose resuelto, no la disponibilidad real de la imagen. El `.env.example` conserva deliberadamente la referencia de ejemplo `git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6-REPLACE_WITH_TESTED_TAG`; debe sustituirse por la referencia inmutable de un artefacto cuya promoción haya sido aprobada antes de cualquier despliegue.

No se inició ni recreó ningún contenedor; no se conectó a PROD, no se modificó su almacenamiento y no se ejecutaron migraciones ni pruebas de aplicación. Los tres archivos operativos permanecen modificados únicamente en el checkout local de Gitea, rama `main`, cuyo HEAD local y remoto se verificó en `38537b1fe16d2416c596c72e16f16ef9b81d4992`. No se hizo commit ni push al repositorio operativo.


## 27. Fijación del digest de imagen en el entorno PROD (2-dic-2026)

Se sustituyó en el checkout local del repositorio operativo Gitea `encit/encit-infrastructure` la referencia de ejemplo de imagen de producción por el digest OCI del artefacto OJS 3.5.0-6 previamente publicado y verificado.

### Referencia configurada

```dotenv
OJS_IMAGE=git.infra.encit.unam.mx/encit/revista@sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071
```

La referencia usa digest, no una etiqueta mutable. El artefacto corresponde a la imagen previamente descargada y verificada en PROD; esta modificación sólo fija la referencia declarada en el archivo de ejemplo, no ejecuta una promoción ni un despliegue.

### Verificaciones reportadas

- Se ejecutó `git fetch origin main` antes de la edición.
- La sustitución se aplicó sobre la línea `OJS_IMAGE` del archivo `repos/revista/deploy/production/.env.example`.
- SHA-256 del archivo después de la edición: `73a8660f74690eb4e08f1a70b9b712ade270a2a63b458d3b16505e79a62a136b`.
- `docker compose config --quiet` terminó correctamente con el archivo de ejemplo.
- El modelo Compose resuelto en JSON confirmó que `web`, `worker` y `scheduler` usan exactamente la misma referencia por digest indicada arriba.

### Alcance

La validación corresponde a la configuración Compose y a la coherencia de la referencia de imagen entre los tres servicios. No se inició ni recreó ningún contenedor, no se ejecutó OJS ni MariaDB, no se modificó el host PROD y no se realizaron migraciones o pruebas HTTP. El cambio permanece sin commit ni push en el checkout local de Gitea; la documentación de este PR registra el resultado, pero no publica ni sincroniza los archivos operativos.


## 28. Correspondencia commit–digest y contrato del job/agente Jenkins (2-dic-2026)

### Decisión sobre el artefacto candidato

La referencia OCI que quedó fijada en el `.env.example` de PROD en la sección 27:

```text
git.infra.encit.unam.mx/encit/revista@sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071
```

es un artefacto publicado y verificado previamente, pero fue construido desde el commit `c8ffebc` (`Build hardened OJS 3.5.0-6 Docker image`). No contiene los cambios posteriores del commit `5ecf8c12f2272ebb632bce9e023fedba99ccc55f` (`Add proxy HTTPS and PHP upload limits`), que incorpora la detección de HTTPS detrás del proxy y la configuración PHP de límites de carga.

Por tanto, el digest `3ee56246…` **no representa la versión de código más reciente que se pretende promover** y no debe describirse como equivalente al commit `5ecf8c1`. Se conserva como artefacto histórico verificado, pero queda descartado como candidato de promoción de la versión actual.

La versión de código objetivo es la implementación que contiene `5ecf8c1` (o su descendiente vigente al momento de integrar). El flujo acordado es:

1. Actualizar y revisar la rama fuente de `encit/revista`; comprobar su HEAD y los archivos de contrato.
2. Integrar la implementación mediante el flujo de revisión correspondiente en `encit/revista:main`.
3. Confirmar que el HEAD de `main` contiene Dockerfile, `docker/php/encit-ojs.ini`, OJS `3.5.0-6` y los cambios de HTTPS/proxy y límites PHP.
4. Ejecutar el pipeline exclusivamente contra `main`, construir y probar la imagen desde ese checkout, publicarla con etiqueta del SHA completo y registrar el digest OCI resultante.
5. Descargar y validar ese mismo digest en TEST; sólo después de aprobación explícita podrá fijarse como candidato PROD y promoverse sin reconstrucción.

No se asigna un digest nuevo en esta sección porque todavía no existe evidencia de una imagen construida desde el HEAD integrado en `main`. El valor anterior del `.env.example` debe considerarse referencia histórica pendiente de reemplazo antes de una promoción; no se debe desplegar PROD con él bajo la afirmación de que incluye `5ecf8c1`.

### Contrato requerido para el job Jenkins

El Jenkinsfile vive en el repositorio de infraestructura `encit/encit-infrastructure`, mientras que el código que se construye vive en `encit/revista`. Esta separación debe reflejarse explícitamente en la configuración:

- **Tipo:** Multibranch Pipeline cuyo SCM/script source sea el repositorio de infraestructura y cuyo Jenkinsfile sea `repos/revista/ci/Jenkinsfile`.
- **Rama autorizada:** sólo la rama `main` del repositorio de infraestructura debe habilitar la publicación. El guard `BRANCH_NAME == 'main'` corresponde a esa rama del job; no demuestra por sí mismo qué commit de aplicación se construye.
- **Checkout de aplicación:** el Jenkinsfile debe seguir solicitando explícitamente `encit/revista:main`, registrar el SHA completo obtenido y construir desde el directorio de ese checkout. No habilitar builds/publicaciones desde feature, release ni refs arbitrarias.
- **Disparador de cambios de aplicación:** un webhook o mecanismo de orquestación/polling de `encit/revista:main` debe solicitar la ejecución del job. El webhook del repositorio de infraestructura, por sí solo, no garantiza que un cambio en el repositorio de aplicación dispare un build.
- **Credenciales:** `gitea-jenkins-token` debe ser de sólo lectura para clonar el repositorio de aplicación; `gitea-registry` debe tener únicamente permisos necesarios para publicar/leer el paquete `encit/revista`. Su existencia, tipo y alcance no están verificados; no se consultará Jenkins para repetir pruebas por decisión del usuario.
- **Gobierno:** los builds de ramas/PR no confiables no reciben credenciales de publicación. No hay despliegues automáticos a PROD en este Jenkinsfile.

### Contrato requerido para el agente

El Jenkinsfile revisado aún declara `agent any` y comprueba `docker`/ `docker info` durante el preflight. Esto detecta un agente sin Docker funcional, pero no lo restringe a un nodo preparado. La configuración requerida antes de habilitar el job es:

- Crear/seleccionar un agente dedicado con etiqueta acordada, por ejemplo `ojs-docker`, y cambiar el Jenkinsfile a esa etiqueta en una modificación revisada antes de habilitar la publicación.
- El agente debe disponer de Docker CLI compatible y acceso funcional al daemon Docker/DinD autorizado; `docker info` debe funcionar para el usuario de ejecución sin privilegios administrativos innecesarios.
- Debe tener conectividad HTTPS y confianza en la CA interna para Gitea/Registry, DNS institucional, espacio suficiente para capas y caché, y permisos de escritura limitados a su workspace.
- El agente debe permitir `docker build`, `docker run`, `docker login`, `docker push`, `docker pull` e inspección de imágenes. El preflight existente sólo comprueba CLI y daemon; no valida por sí mismo Registry, credenciales ni capacidad de publicación.
- El almacenamiento de credenciales Docker debe ser temporal y limpiarse al terminar el paso; el Jenkinsfile preparado ya usa `DOCKER_CONFIG` temporal con limpieza.
- No usar un agente compartido arbitrario ni permitir que jobs no confiables compartan el daemon con credenciales de publicación.

### Estado y límites de validación

- La relación commit–digest indicada arriba se deriva del historial de la rama de aplicación y de la evidencia previa de construcción/publicación del digest; no se ha reconstruido ni modificado el artefacto.
- El job Multibranch, el disparador entre repositorios, la etiqueta del agente y las credenciales no se han configurado ni verificado.
- El Jenkinsfile local revisado todavía usa `agent any`; la etiqueta `ojs-docker` es un requisito de configuración/cambio pendiente, no una condición ya aplicada.
- No se hicieron nuevas llamadas a consola, API, endpoints ni parser de Jenkins. No se ejecutó el pipeline, ni se construyó/publicó otra imagen.
- No se inició OJS/MariaDB ni se desplegó o modificó PROD.
- La documentación de este PR no sincroniza los archivos operativos de Gitea ni modifica el checkout local.

**Criterio para cerrar la correspondencia:** el digest candidato sólo se acepta cuando el registro de build demuestra el mismo SHA de aplicación que quedó integrado en `main`, y el digest de ese build es el que se descarga y valida en TEST. La promoción PROD debe reutilizar exactamente ese digest.


## 29. Confirmación del estado remoto de las ramas de aplicación (2-dic-2026)

El administrador ejecutó `git fetch origin main feature/ojs-3.5-dockerfile` en el checkout de `encit/revista`. Git informó que ambas referencias se obtuvieron correctamente desde el remoto institucional.

### HEAD remotos observados

| Rama | HEAD | Fecha | Asunto |
|---|---|---|---|
| `main` | `9d1f0ceefd44e2d04d3cc1a529ca616038ab1277` | 2026-11-26 15:13:49 -0600 | `docs: inicializar repositorio de Revista Xitle` |
| `feature/ojs-3.5-dockerfile` | `5ecf8c12f2272ebb632bce9e023fedba99ccc55f` | 2026-12-01 11:16:25 -0600 | `Add proxy HTTPS and PHP upload limits` |

### Contrato de archivos y relación entre ramas

La consulta `git ls-tree -r --name-only` mostró:

- En `origin/main` no aparecen `Dockerfile` ni `docker/php/encit-ojs.ini`.
- En `origin/feature/ojs-3.5-dockerfile` aparecen ambos archivos.
- `git merge-base --is-ancestor origin/feature/ojs-3.5-dockerfile origin/main` devolvió falso; la salida reportada fue: La feature todavía no está contenida en main.

### Decisión confirmada

La evidencia actual confirma que la implementación Docker de OJS 3.5.0-6 y sus ajustes de HTTPS/proxy y límites PHP siguen en la rama feature, no en `main`. Por tanto:

1. No ejecutar ni habilitar la publicación desde el estado actual de `main`; el control de contrato del pipeline debe fallar cerrado.
2. Integrar la implementación desde `feature/ojs-3.5-dockerfile` mediante el flujo de revisión/aprobación de Gitea.
3. Después de la integración, volver a obtener el HEAD remoto de `main` y comprobar que contiene los archivos y cambios esperados.
4. Construir desde ese HEAD de `main`, registrar el SHA de aplicación y obtener un digest OCI nuevo.
5. Validar ese digest en TEST y promover exactamente el mismo digest a PROD tras aprobación explícita.

El digest `sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`, construido desde `c8ffebc`, se mantiene como artefacto histórico previamente verificado; no se considera la imagen de la versión actual `5ecf8c1` ni el candidato para representar los cambios que aún no se integran.

### Alcance

Esta comprobación actualizó referencias remotas y leyó el árbol de ambas ramas. No modificó archivos ni ramas de Gitea, no integró commits, no ejecutó Jenkins, no construyó ni publicó imágenes y no desplegó OJS/MariaDB. La documentación del PR de GitHub registra la evidencia; no sincroniza automáticamente los repositorios operativos.


## 30. Actualización del PR de integración de OJS en Gitea (2-dic-2026)

El administrador confirmó que el push a Gitea terminó correctamente y actualizó la rama
`feature/ojs-3.5-dockerfile` del repositorio privado `encit/revista`:

- Rama: `feature/ojs-3.5-dockerfile`.
- HEAD anterior reportado: `5ecf8c1`.
- Nuevo HEAD reportado por el remoto: `1caef74`.
- Resultado de push: `feature/ojs-3.5-dockerfile -> feature/ojs-3.5-dockerfile`.
- PR de Gitea actualizado: [encit/revista PR #1](https://git.infra.encit.unam.mx/encit/revista/pulls/1).

### Correcciones incorporadas

- En `docs/01-ARQUITECTURA-TEST.md`, se corrigió la numeración del encabezado de endurecimiento de imagen de sección 6 a sección 7.
- En `docs/02-IMAGEN-OJS.md`, la sección 9 ahora identifica como histórica la validación de la imagen con digest `sha256:fc6c786114056dc70319c2a04f4a26389ab80f9b85613cbba1074b6a792146c5`.
- Se aclaró que ese digest fue construido antes del commit `5ecf8c1`, no incorpora los cambios posteriores de HTTPS detrás del proxy y límites PHP, y no debe promoverse como artefacto de la versión integrada.
- Se estableció que, después de integrar en `main`, deberá construirse y validarse una nueva imagen desde el HEAD integrado para identificar el artefacto candidato.

### Alcance y estado

El remoto confirmó la recepción del push y enlazó al PR existente. Esta evidencia no demuestra que el PR haya sido fusionado. No se ha confirmado integración en `main`, no se ha ejecutado Jenkins, no se ha construido ni publicado una imagen nueva y no se ha desplegado OJS/MariaDB en TEST o PROD.

La documentación de este PR de GitHub registra el avance; no sincroniza ni modifica los repositorios operativos Gitea.

## 31. Integración de OJS en main y retiro de la rama feature (2-dic-2026)

El administrador confirmó que el PR #1 de Gitea del repositorio privado `encit/revista` fue fusionado y cerrado correctamente.

### Evidencia de integración

- Rama destino: `main`.
- Merge commit observado en `origin/main`: `21ae67c0dbfaf318b012d88f3df514cc1769188c`.
- La comprobación ejecutada en el checkout local confirmó que el commit `1caef74`, que contenía las correcciones documentales revisadas en la rama feature, está integrado en `main`.
- El PR de Gitea quedó fusionado y cerrado; la interfaz informó que la rama fuente podía eliminarse.

### Retiro de la rama remota

Tras autorización expresa, el administrador ejecutó `git push origin --delete feature/ojs-3.5-dockerfile`. La consulta posterior de referencias remotas confirmó:

- `OK: rama remota eliminada`.
- El HEAD remoto de `main` permaneció en el merge commit indicado arriba.
- El checkout local continúa en `feature/ojs-3.5-dockerfile`; no se eliminó la rama local.
- Permanecen sin seguimiento los respaldos `Dockerfile.bak-https-proxy-20261130-175740`, `Dockerfile.bak-php-limits-20261130-184809` y el directorio `deploy/`. No se modificaron ni eliminaron.

### Alcance y siguiente etapa

La integración de código en Gitea y la eliminación de la rama remota quedaron confirmadas por la salida compartida por el administrador. Esto no equivale a construir ni publicar una nueva imagen.

- No se ejecutó Jenkins ni se configuraron job, agente o credenciales.
- No se construyó ni publicó una imagen nueva.
- El digest histórico `sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071` no debe atribuirse al HEAD integrado ni considerarse candidato que incorpore los cambios de HTTPS/proxy y límites PHP.
- No se iniciaron contenedores OJS/MariaDB ni se desplegó o modificó PROD.

El siguiente paso técnico es preparar y construir, con autorización específica, una imagen desde el HEAD integrado de `main`, registrar la correspondencia commit–digest y validar el artefacto en TEST antes de considerar cualquier promoción.


## 32. Construcción local aislada de la imagen OJS desde main (2-dic-2026)

Después de confirmar la integración del código en Gitea, el administrador autorizó construir localmente una nueva imagen desde el HEAD integrado de `encit/revista:main`.

### Origen y resultado

- HEAD de `main` utilizado: `21ae67c0dbfaf318b012d88f3df514cc1769188c`.
- Se confirmó la presencia de `Dockerfile` y `docker/php/encit-ojs.ini`, con versión OJS `3.5.0-6`.
- La construcción terminó correctamente: Docker reportó `15/15 FINISHED`.
- Imagen local: `encit/revista:ojs-3.5.0-6-main-21ae67c0`.
- Image ID: `sha256:c4aac4a04211325b13692a72f622cbbf0178653e707f8fbf965cabe9256deda7`.
- Manifest list digest exportado: `sha256:c4aac4a04211325b13692a72f622cbbf0178653e707f8fbf965cabe9256deda7`.
- Tamaño reportado: 297,989,485 bytes.
- Fecha de creación reportada: 2026-12-02 16:35:23 -0600.
- La imagen usa como base `php:8.3-apache-bookworm@sha256:353569a793b80b5e7e90bd750f5939e21b9f2a96b22cf77d6`.

### Protección de la instancia TEST existente

Antes de construir, el administrador comprobó que OJS web estaba `running` y MariaDB `healthy` en TEST. Después de la construcción confirmó que ambos servicios conservaron sus contenedores, imagen y estado.

La construcción fue local y aislada: no recreó ni reinició los servicios existentes, no publicó la imagen al Registry y no desplegó la nueva imagen en `https://xitle.test.encit.unam.mx/`.

### Alcance y siguiente validación

Este resultado demuestra que la imagen se construyó desde el commit integrado de `main`; por sí solo no demuestra que la nueva imagen arranque correctamente ni que supere pruebas funcionales de OJS.

- No se ejecutó Jenkins.
- No se publicó la imagen al Registry.
- No se sustituyó ni modificó el OJS que ya está en TEST.
- No se desplegó ni modificó PROD.

El siguiente paso es validar la imagen nueva mediante un contenedor temporal aislado, sin montar los datos ni la configuración de la instancia TEST existente y sin interferir con sus puertos o servicios. La publicación al Registry y cualquier sustitución de la instancia TEST requieren autorización separada.


## 33. Validación aislada de arranque de la imagen OJS construida desde main (2-dic-2026)

El administrador autorizó ejecutar un contenedor temporal de la imagen local `encit/revista:ojs-3.5.0-6-main-21ae67c0`, sin volúmenes de la instancia TEST y sin conectarlo a su red.

### Resultados observados

- Image ID comprobado: `sha256:c4aac4a04211325b13692a72f622cbbf0178653e707f8fbf965cabe9256deda7`.
- Apache: `apache2ctl configtest` devolvió `Syntax OK`.
- PHP: `8.3.37`.
- Extensiones comprobadas y presentes: `bcmath`, `ftp`, `gd`, `intl`, `mysqli`, `pdo_mysql` y `zip`.
- Archivos: presentes `/var/www/html/index.php`, `/var/www/html/config.TEMPLATE.inc.php` y `/var/ojs-files`.
- No existe `/var/www/html/config.inc.php` en la imagen, conforme al diseño de configuración externa.
- HTTP local: `200`.
- Logs: Apache 2.4.71 con PHP 8.3.37 inició normalmente y atendió la solicitud GET / con estado 200.
- Limpieza: el contenedor temporal fue eliminado correctamente.

### Alcance y límites

La prueba valida el arranque básico del contenedor, Apache, PHP, extensiones, archivos y respuesta HTTP. No valida conexión a MariaDB, instalación funcional de OJS, proxy HTTPS ni flujos de carga de archivos.

El administrador confirmó que el contenedor temporal se ejecutó y eliminó. La instancia existente `https://xitle.test.encit.unam.mx/` no se modificó; no se montaron sus volúmenes ni se recrearon sus servicios.

No se publicó la imagen al Registry, no se ejecutó Jenkins y no se desplegó PROD.

### Siguiente etapa propuesta

La imagen local superó el smoke test aislado. El paso siguiente puede ser revisar el contrato de despliegue y preparar la promoción/publicación al Registry, conservando el mismo artefacto por digest. La publicación y cualquier actualización de la instancia TEST deben autorizarse por separado.


## 34. Publicación de la imagen OJS construida desde main en Gitea Registry (2-dic-2026)

Después de la construcción local y del smoke test aislado documentados en las secciones 32 y 33, el administrador autorizó publicar el mismo artefacto en el Container Registry institucional.

### Referencia publicada

```text
git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6-main-21ae67c0
```

- Commit de aplicación de origen: `21ae67c0dbfaf318b012d88f3df514cc1769188c` (rama `main` de `encit/revista`).
- Digest OCI informado por `docker push`: `sha256:c4aac4a04211325b13692a72f622cbbf0178653e707f8fbf965cabe9256deda7`.
- Image ID local antes y después de publicar: `sha256:c4aac4a04211325b13692a72f622cbbf0178653e707f8fbf965cabe9256deda7`.
- El push terminó correctamente; Docker reportó las capas como `Pushed` o `Layer already exists`.
- La comprobación posterior `docker manifest inspect` de la referencia etiquetada terminó correctamente y confirmó que el Registry devuelve el manifiesto.
- La configuración temporal `DOCKER_CONFIG` se eliminó al finalizar. No se incorporaron credenciales al artefacto ni a la documentación.

### Alcance y límites

La publicación conserva el artefacto construido y probado; no hubo reconstrucción durante el push. La coincidencia entre el digest informado por el Registry y el Image ID local coincide con la identidad registrada en la sección 32.

Esta operación sólo publicó la imagen. No descargó ni desplegó el artefacto en TEST o PROD, no reinició ni modificó los servicios OJS/MariaDB existentes, no ejecutó migraciones y no ejecutó Jenkins. La instancia TEST existente permanece fuera del alcance de esta operación.

### Estado

La imagen está publicada y el manifiesto remoto es accesible. El digest anterior identifica el artefacto candidato construido desde el HEAD integrado de `main`; cualquier despliegue o promoción a TEST/PROD requiere revisión y autorización específicas. La publicación no constituye aprobación de despliegue ni cierre del proceso de validación funcional.

## 35. Actualización de la instancia OJS TEST al digest construido desde main (2-dic-2026)

El administrador autorizó actualizar la instancia TEST existente. La actualización se realizó sobre el servicio de aplicación definido por el Compose activo en `/srv/encit/apps/revista/dev/deploy/testing/compose.yaml`, no sobre la plantilla de infraestructura ubicada en el checkout `encit-infrastructure`.

### Identificación previa de la instancia

- Proyecto Compose: `encit-revista-test`.
- Archivo efectivo: `/srv/encit/apps/revista/dev/deploy/testing/compose.yaml`.
- Servicio OJS existente: `web`; el Compose activo no define servicios `worker` ni `scheduler`.
- Imagen anterior: `encit/revista:ojs-3.5.0-6-test`.
- Digest anterior observado: `sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`.
- MariaDB: `mariadb:11.8.9`, fijada por digest `sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`; estado `healthy`.
- La configuración de OJS se monta como sólo lectura. Los directorios persistentes de archivos, publicación y caché se mantienen como montajes del contenedor.

### Actualización ejecutada

Se resolvió la variable `IMAGE` del Compose a la referencia inmutable:

```text
git.infra.encit.unam.mx/encit/revista@sha256:c4aac4a04211325b13692a72f622cbbf0178653e707f8fbf965cabe9256deda7
```

- `docker compose pull web` descargó correctamente la imagen.
- `docker compose up -d --no-deps --force-recreate web` recreó exclusivamente el servicio `web`.
- El contenedor `encit-revista-test-web-1` quedó en estado `running`.
- La imagen declarada y el Image ID observado corresponden al digest nuevo: `sha256:c4aac4a04211325b13692a72f622cbbf0178653e707f8fbf965cabe9256deda7`.
- El ContainerID de `encit-revista-test-db-1` antes y después de la operación fue el mismo. MariaDB no se recreó y permaneció `healthy`.
- La salida de Compose mostró únicamente `db` y `web`; no se incluyó ningún otro servicio en la actualización.

### Comprobación funcional básica de la portada y ruta de revista

En la comprobación posterior, el administrador reportó:

- La portada `/` respondió `HTTP 200` después de seguir redirecciones (URL final: `https://xitle.test.encit.unam.mx/`).
- El HTML incluye el título `Open Journal Systems` y el cuerpo usa las clases `pkp_page_index pkp_op_index`, coherentes con el renderizado de una página de OJS/PKP.
- La ruta `/index.php/index` respondió `HTTP 200` (URL final sin redirección adicional).
- El filtro de los logs de los últimos diez minutos no encontró coincidencias con los patrones consultados para errores PHP fatales, excepciones no capturadas o errores de base de datos.

Estos resultados acreditan que la aplicación entrega la portada y resuelve la ruta principal sin errores de aplicación visibles en la ventana de logs consultada. No constituyen una prueba exhaustiva de autenticación, operaciones de escritura, correo, carga de archivos ni flujos editoriales.

### Validación HTTP posterior a la actualización

El administrador consultó `https://xitle.test.encit.unam.mx/` desde el host TEST y compartió los siguientes resultados:

- Código HTTP: `200`.
- Tiempo de conexión reportado por curl: `0.000885 s`.
- Tiempo total reportado por curl: `0.403749 s`.
- Los logs del contenedor muestran Apache `2.4.71` con PHP `8.3.37` iniciado normalmente.
- La solicitud `GET /` aparece en el access log con estado `200`.

Esta comprobación confirma que el endpoint HTTPS TEST responde y que Apache atendió la solicitud raíz después de actualizar la imagen. No demuestra por sí sola que el flujo de instalación, autenticación, base de datos, envío de correo, carga de archivos o funciones editoriales de OJS estén operativos.

### Alcance y límites

La actualización del contenedor de aplicación quedó confirmada por la salida compartida por el administrador. Se conservaron MariaDB y los montajes persistentes; no se ejecutaron migraciones ni se modificó PROD. Esta evidencia todavía no demuestra por sí sola la disponibilidad HTTP de extremo a extremo ni la instalación funcional de OJS; esas comprobaciones deben registrarse separadamente si se realizan.

No se ejecutó Jenkins. La operación fue manual mediante Docker Compose en TEST. No se modificó el Compose activo ni el archivo `.env`.

La documentación de este PR registra la operación observada; no sincroniza ni modifica los repositorios operativos de Gitea.

## 36. Cierre de pruebas funcionales básicas de OJS TEST y requisito de idioma (1-dic-2026)

### Operaciones funcionales realizadas

El administrador confirmó que creó una revista de prueba en OJS TEST y realizó un envío de prueba (artículo). Posteriormente indicó que decidió eliminar ese envío antes de comenzar el trabajo de producción. Más tarde confirmó expresamente: «Borré la revista».

Para mantener la trazabilidad sin atribuir acciones no confirmadas:

- **Crear revista:** confirmado.
- **Enviar/subir artículo de prueba:** confirmado.
- **Decisión de eliminar el envío de prueba:** confirmada.
- **Eliminación efectiva del envío/artículo:** no se recuperó una confirmación independiente; no se registra como completada.
- **Eliminar la revista de prueba:** confirmado por el administrador.
- **Limpieza del archivo PDF privado asociado al envío:** no quedó verificada de forma independiente.

La eliminación de la revista no debe interpretarse como prueba de que el archivo privado asociado al envío fue eliminado físicamente del almacenamiento. No se debe borrar manualmente ningún residuo sin identificar primero el montaje y confirmar su pertenencia.

### Idioma de OJS

Durante las pruebas, el administrador identificó que la configuración regional `es_MX` producía encabezados visibles como `##`. Cambió la configuración para utilizar únicamente el locale `es`.

**Requisito funcional y de configuración:** utilizar español con locale `es`; no utilizar `es_MX`. Las futuras plantillas y procedimientos de instalación/configuración deben conservar esta decisión y no volver a habilitar `es_MX` como idioma principal, instalado o soportado.

### Estado funcional de TEST

Además de las operaciones anteriores, después de actualizar la imagen OJS al digest `sha256:c4aac4a04211325b13692a72f622cbbf0178653e707f8fbf965cabe9256deda7`, el administrador confirmó que inició sesión y que la instancia funciona correctamente. Las respuestas HTTP 200 de la portada y de `/index.php/index` y la ausencia de coincidencias de errores PHP/SQL en la ventana de logs consultada quedaron registradas en la sección 35.

Esta evidencia cierra la comprobación funcional de TEST comunicada por el administrador; no implica que se haya verificado la eliminación física de archivos residuales ni que se haya desplegado OJS en PROD.

### Siguiente etapa: preflight de producción

El siguiente trabajo es continuar el preflight de sólo lectura del host PROD `10.129.101.2`, antes de instalar paquetes, solicitar certificados, modificar Nginx o iniciar OJS. Ya se había confirmado que `/data` está montado sobre `/dev/sdb1` (ext4, aproximadamente 65.5 TB), Docker está activo y existe la red `encit_prod_edge`; no se habían encontrado contenedores ni imágenes OJS/MariaDB, y únicamente SSH aparecía escuchando en la inspección inicial.

Queda por inspeccionar la estructura real de directorios y la preparación de Certbot/Let's Encrypt, Nginx, Docker y redes/puertos; también confirmar desde fuera del host la accesibilidad TCP pública de los puertos 80 y 443. No instalar Certbot, solicitar/emitir certificados, modificar firewall/DNS/Nginx ni levantar OJS como parte de este preflight. Cualquier cambio posterior requiere autorización específica.

## 37. Revisión y corrección del contrato de despliegue PROD en infraestructura (2-dic-2026)

Se revisaron los cambios locales, todavía no confirmados, del repositorio operativo Gitea `encit/encit-infrastructure`, rama `main`, en los siguientes archivos autorizados:

- `repos/revista/deploy/production/docker-compose.yml`
- `repos/revista/deploy/production/.env.example`
- `repos/revista/ci/Jenkinsfile`

La referencia local y `origin/main` estaban sincronizadas en el commit `38537b1fe16d2416c596c72e16f16ef9b81d4992`. El árbol de trabajo mostraba modificaciones en esos tres archivos. No se encontraron errores con `git diff --check`.

### Contrato Compose PROD

Se corrigió la plantilla Compose para:

- Fijar MariaDB `11.8.9` por digest OCI: `sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`.
- Recibir la imagen OJS mediante la variable obligatoria `OJS_IMAGE`, sin construir una referencia mutable desde un tag.
- Exigir las variables de las rutas de configuración, archivos privados, publicación y caché al resolver los montajes.
- Montar `config.inc.php` en solo lectura.
- Montar los archivos privados de OJS en `/var/ojs-files`, coherente con la ruta interna de la imagen.
- Mantener `web` conectado a `ojs_internal` y a la red externa `encit_prod_edge`, con alias `revista-prod-web` para el proxy.
- Mantener `worker` y `scheduler` exclusivamente en `ojs_internal`; no se exponen directamente a la red perimetral.

### Referencias y persistencia de PROD

El ejemplo de entorno utiliza:

- URL pública `https://xitle.encit.unam.mx`.
- Imagen OJS por digest: `git.infra.encit.unam.mx/encit/revista@sha256:c4aac4a04211325b13692a72f622cbbf0178653e707f8fbf965cabe9256deda7`, correspondiente al artefacto construido desde `encit/revista:main` en el commit `21ae67c0dbfaf318b012d88f3df514cc1769188c` y publicado previamente en el Registry.
- MariaDB en `/srv/encit/data/revista/prod/mariadb`.
- Configuración y caché en `/srv/encit/data/revista/prod/config` y `/srv/encit/data/revista/prod/cache`.
- Archivos privados y publicación en HDD: `/data/encit/data/revista/prod/files` y `/data/encit/data/revista/prod/public`.

Los valores de contraseñas y credenciales del ejemplo siguen siendo marcadores; no se documentan ni se crean secretos reales.

### Estado del Jenkinsfile

La versión revisada del Jenkinsfile limita el pipeline a la rama `main`, obtiene por separado el repositorio de aplicación `encit/revista`, valida la presencia del Dockerfile y del INI PHP de OJS 3.5.0-6, construye y ejecuta smoke tests de imagen, y publica una etiqueta asociada al commit para recuperar y registrar el digest del repositorio.

El pipeline revisado no contiene actualmente etapas de despliegue TEST/PROD, aprobación productiva, conexión SSH ni respaldo remoto. Por tanto, se considera un flujo de build/publicación, no un pipeline completo de promoción. La automatización de despliegue queda pendiente de diseño y autorización; no se añadió ni ejecutó en esta etapa.

### Alcance, validación y límites

- Los cambios de Compose y del ejemplo de entorno fueron aplicados localmente y el administrador confirmó que `git diff --check` no reportó errores.
- Se revisaron las referencias de imagen mostradas por los archivos: OJS por digest nuevo y MariaDB por versión y digest.
- No se ejecutó `docker compose config`, no se descargaron imágenes y no se iniciaron servicios.
- No se ejecutó Jenkins ni se probaron sus credenciales o agentes.
- No se hizo commit ni push en Gitea; los tres archivos permanecen como modificaciones locales pendientes de revisión.
- No se desplegó ni modificó PROD y no se ejecutaron migraciones.
- La plantilla `.env.example` no equivale a un `.env` real y no contiene credenciales de producción.

Esta sección actualiza la secuencia de trabajo descrita al final de la sección 36: el paso inmediato realizado fue la revisión/corrección documental del contrato PROD en el repositorio de infraestructura, no un despliegue ni una nueva inspección operativa del host.

La documentación del PR de GitHub registra los hallazgos y cambios reportados; no sincroniza automáticamente Gitea ni aplica cambios en los servidores.


## 38. Validación estática del contrato Compose PROD

**Fecha:** 2 de diciembre de 2026.

Después de la revisión de los cambios locales en el repositorio Gitea `encit/encit-infrastructure`, se ejecutó una validación estática del Compose de producción en el host de pruebas, utilizando exclusivamente `repos/revista/deploy/production/.env.example` como archivo de interpolación.

### Resultado

- `docker compose config --quiet` terminó correctamente: sintaxis e interpolación válidas.
- `docker compose config --images` resolvió los tres servicios OJS a `git.infra.encit.unam.mx/encit/revista@sha256:c4aac4a04211325b13692a72f622cbbf0178653e707f8fbf965cabe9256deda7`.
- MariaDB resolvió a `mariadb:11.8.9@sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`.
- `git diff --check` terminó sin errores de whitespace en los tres archivos modificados.

### Alcance y pendientes

La validación fue estática. No descargó imágenes, no creó ni inició servicios, no ejecutó Jenkins y no modificó PROD. Tampoco constituye una prueba de arranque ni de conectividad entre servicios.

Se identificó un pendiente de diseño en Jenkins: el digest publicado se conserva actualmente en una variable del pipeline y se imprime, pero no se genera un artefacto durable que permita a una etapa o proceso posterior consumir y verificar exactamente la imagen publicada. Antes de diseñar una promoción automatizada deberá decidirse cómo persistir el manifiesto de release (repositorio, commit, etiqueta y digest). No se modificó el Jenkinsfile para resolverlo en esta validación.

Los tres archivos del repositorio Gitea continúan como modificaciones locales pendientes de revisión; no se hizo commit ni push. No se desplegó ni modificó PROD y no se ejecutaron migraciones. Esta documentación del PR GitHub no sincroniza Gitea ni aplica cambios en los servidores.


## 39. Persistencia del manifiesto de publicación en Jenkins

**Fecha:** 2 de diciembre de 2026.

Se resolvió el mecanismo de persistencia del digest de imagen que había quedado pendiente en la sección 38. El Jenkinsfile local de `encit/encit-infrastructure` sustituye la etapa anterior de publicación por una única etapa denominada `Publish image and archive release manifest`; no mantiene dos etapas ni publica la imagen dos veces.

Después de publicar y recuperar la imagen etiquetada con el commit de aplicación, el pipeline valida el formato del commit, la referencia OCI del repositorio esperado y el número de build. A continuación genera `release-manifest.json` con:

- Repositorio de aplicación, rama y commit exacto.
- Repositorio de imagen, etiqueta asociada al commit, digest SHA-256 y referencia inmutable `repositorio@sha256:...`.
- Número del build de Jenkins.

El pipeline usa `writeFile` para generar el manifiesto y `archiveArtifacts(artifacts: 'release-manifest.json', fingerprint: true)` para conservarlo como artefacto del build y generar su fingerprint. La futura promoción deberá recuperar el manifiesto del build elegido, validar su contenido y desplegar exclusivamente el campo `image.reference`; no deberá reconstruir la imagen ni resolver una etiqueta mutable.

### Validación y límites

- El administrador confirmó que el Jenkinsfile contiene una sola etapa de publicación y una sola llamada a `archiveArtifacts`.
- `git diff --check -- repos/revista/ci/Jenkinsfile` terminó sin errores.
- La revisión del diff confirma que el manifiesto se genera después de obtener y validar el digest.
- No se ejecutó Jenkins; la ejecución real, la creación del artefacto y su fingerprint siguen pendientes de prueba.
- La retención efectiva depende de la política de descarte de builds de Jenkins. Debe configurarse para cubrir el periodo de promoción y auditoría requerido.
- El cambio permanece local en Gitea `encit/encit-infrastructure`; no se hizo commit ni push. No se añadieron etapas de despliegue, SSH, aprobación productiva ni migraciones, y PROD no fue modificado.

Esta sección reemplaza el pendiente de diseño descrito en la sección 38: el mecanismo elegido es el artefacto `release-manifest.json` archivado y fingerprinted por el propio build de Jenkins. La documentación del PR de GitHub no sincroniza automáticamente el repositorio Gitea ni aplica cambios en los servidores.


## 40. Estado de instalación de jobs Jenkins y corrección del preflight de retención

**Fecha:** 2 de diciembre de 2026.

El administrador aclaró que actualmente no hay ningún job instalado/configurado en Jenkins para este proyecto. El único job de prueba creado durante la preparación de la plataforma fue eliminado.

Por tanto, la consulta anterior de archivos `config.xml` bajo `$JENKINS_HOME/jobs` no encontró resultados y terminó sin salida ni errores. Ese resultado es coherente con la ausencia de jobs; no demuestra un fallo de Jenkins ni una política de retención sin configurar en un job existente. La instrucción posterior de localizar `config.xml` de un job fue innecesaria y queda corregida por esta aclaración.

### Consecuencias para la siguiente etapa

- No existe actualmente un job de Revista Xitle cuya política individual de retención pueda inspeccionarse.
- El Jenkinsfile y el mecanismo `release-manifest.json`/fingerprint están preparados en el cambio local del repositorio de infraestructura, pero no han sido ejecutados por Jenkins.
- Antes de probar el pipeline será necesario crear/configurar explícitamente el job persistente, apuntarlo al repositorio y rama correspondientes, y definir su política de retención.
- La creación/configuración del job y la ejecución del pipeline son acciones futuras; no se realizaron en esta etapa.

No se modificó Jenkins, no se creó ningún job, no se ejecutó ningún build y no se publicaron imágenes adicionales. Tampoco se modificaron los servicios OJS, TEST o PROD. Los cambios del repositorio Gitea continúan sujetos a su revisión y autorización independiente.

## 41. Autorización para continuar con la configuración operativa de Jenkins

**Fecha:** 2 de diciembre de 2026.

El administrador autorizó continuar con los cambios operativos y avanzar a la siguiente etapa. Se mantiene como hecho de partida que Jenkins no tiene actualmente ningún job instalado para Revista Xitle: el único job de prueba creado anteriormente fue eliminado, tal como se registró en la sección 40.

### Siguiente paso autorizado

Preparar y configurar un job persistente de tipo **Pipeline from SCM** para Revista Xitle, utilizando el Jenkinsfile versionado en el repositorio Gitea `encit/encit-infrastructure`. El job deberá apuntar a la rama `main` y a la ruta `repos/revista/ci/Jenkinsfile`, sujeto a verificar los nombres y valores exactos en la configuración de Jenkins antes de guardar.

La configuración inicial debe limitarse al pipeline actual de build, pruebas de imagen, publicación al Registry y archivo de `release-manifest.json`. La política de retención deberá conservar los builds y manifiestos durante el periodo requerido para promoción y auditoría; su valor se definirá al configurar el job, no se presume que exista actualmente.

### Límites de esta autorización

La autorización para continuar no equivale a autorización para desplegar OJS ni para modificar datos o servicios de TEST/PROD. La primera ejecución del job publicará una imagen en el Registry y archivará su manifiesto; antes de ejecutarla se confirmará que el job apunta al repositorio/rama/Jenkinsfile correctos y que sus credenciales y agente Docker están disponibles. No se incluyen etapas de despliegue, SSH, migraciones, respaldos remotos ni cambios de firewall/DNS/proxy.

No se ha creado todavía el job ni ejecutado un build desde esta documentación. La configuración real y sus resultados deberán registrarse después de que el administrador los aplique y comparta la evidencia correspondiente.



## 42. Commit y publicación de los cambios del contrato PROD y Jenkinsfile en Gitea

**Fecha:** 2 de diciembre de 2026.

El administrador confirmó la creación y publicación del commit `4d229639c919503ec33747fa79db93af98a244ef` en la rama `main` del repositorio operativo Gitea `encit/encit-infrastructure`.

El commit contiene exclusivamente los tres archivos revisados en las secciones 37–39:

- `repos/revista/deploy/production/docker-compose.yml`
- `repos/revista/deploy/production/.env.example`
- `repos/revista/ci/Jenkinsfile`

### Resultado

La salida de `git push origin main` confirmó la actualización remota de `38537b1` a `4d22963` (`main -> main`). La operación de publicación terminó correctamente. Antes del push se había confirmado que el commit local existía y que la referencia remota seguía en el commit anterior; el primer intento de autenticación falló por credenciales incorrectas, pero el reintento autenticado publicó el commit.

### Alcance y límites

- El cambio quedó publicado en Gitea `main`; no se modificaron otros archivos.
- La publicación de los manifiestos no ejecutó `docker compose up`, no descargó imágenes ni inició/recreó servicios.
- No se desplegó OJS en PROD, no se ejecutaron migraciones ni se modificaron datos persistentes.
- El job de Jenkins sigue pendiente de creación/configuración y el Jenkinsfile aún no ha sido ejecutado por Jenkins.
- La publicación en Gitea no modifica ni sincroniza automáticamente este PR de documentación de GitHub.

Este hito cierra la revisión y publicación de los tres cambios operativos autorizados. El siguiente paso continúa siendo configurar el job persistente de Jenkins desde SCM y verificar su configuración antes de ejecutar el pipeline de build/publicación; no incluye despliegue.

## 43. Configuración inicial del job Jenkins y revisión de credenciales

**Fecha:** 2 de diciembre de 2026.

El administrador avanzó en la interfaz de Jenkins con la configuración del job persistente `revista-xitle`, de tipo Pipeline desde SCM. En la configuración del repositorio de infraestructura indicó:

- Repository URL: `https://git.infra.encit.unam.mx/encit/encit-infrastructure.git`.
- Credencial SCM creada/seleccionada: `gitea-infrastructure-read`, de tipo Gitea Personal Access Token, destinada a lectura del repositorio de infraestructura. El token no se incorpora a esta documentación.
- Rama: `*/main`.
- Script Path: `repos/revista/ci/Jenkinsfile`.
- Jenkins no mostró errores al validar/consultar la configuración SCM.
- Se indicó configurar la retención del job en 30 builds y 30 builds con artefactos.

### Credenciales observadas en Jenkins

En la consulta de credenciales, el administrador reportó los siguientes registros:

- `gitea-jenkins-token`, ámbito Global, descripción «Token API Gitea - cuenta técnica Jenkins ENCiT».
- `gitea-jenkins-api`, ámbito Global, descripción «Token API Gitea - integración Jenkins».

Los identificadores son distintos y no deben tratarse como intercambiables sin revisar el Jenkinsfile y el tipo/alcance efectivo de cada credencial. El administrador confirmó expresamente que `gitea-registry` no existe actualmente en Jenkins. Es un ID esperado por el Jenkinsfile para autenticación del Container Registry y deberá crearse antes de ejecutar el pipeline, una vez confirmado el tipo de credencial requerido por el binding del Jenkinsfile y los permisos mínimos de la cuenta técnica. No se documentan valores secretos.

### Estado y límites

La evidencia compartida confirma que Jenkins no mostró errores en la configuración SCM y que se configuró la retención indicada. No se registra todavía como verificado que el job se haya guardado correctamente, que el agente Docker esté disponible para este job ni que las credenciales requeridas por el Jenkinsfile estén completas. No se ha ejecutado el pipeline, no se ha publicado una imagen nueva y no se ha modificado OJS TEST ni PROD.

La siguiente comprobación es revisar el tipo/binding usado por el Jenkinsfile para `gitea-registry` y el tipo de la credencial `gitea-jenkins-token`, para decidir si se puede reutilizar de forma segura o si debe crearse una credencial específica. No ejecutar el pipeline hasta resolverlo. La primera ejecución seguirá limitada a build, pruebas de imagen, publicación y archivo del manifiesto; no incluye despliegue.

## 44. Corrección y actualización de credenciales Jenkins para las dos cuentas Gitea

**Fecha:** 2 de diciembre de 2026.

Se aclaró que en Gitea existen dos cuentas diferenciadas: `gitea` y `jenkins`. Los tokens y su uso son los siguientes:

| Cuenta Gitea | Token | Uso |
|---|---|---|
| `gitea` | `gitea-infrastructure-read` | Lectura del repositorio `encit/encit-infrastructure` para cargar el Jenkinsfile desde SCM |
| `jenkins` | `jenkins-encit-integration` | Lectura del repositorio privado `encit/revista` durante el checkout de la aplicación |
| `jenkins` | `jenkins-encit-registry` | Autenticación en el Container Registry para publicar y descargar la imagen |

El administrador confirmó que el token `jenkins-encit-registry` tiene los permisos `read:misc`, `write:package`, `read:repository` y `read:user`. Aclaró que Gitea no permite editar los permisos del token y que los permisos de escritura incluyen lectura; por tanto, no se generó otro token ni se modificaron sus permisos.

### Credenciales registradas en Jenkins

El administrador confirmó que Jenkins guardó correctamente las siguientes credenciales, con los IDs requeridos por el Jenkinsfile:

- `gitea-jenkins-token`: tipo **Secret text**, actualizado con el token `jenkins-encit-integration` de la cuenta Gitea `jenkins`. Se conserva el ID porque el Jenkinsfile lo usa para el checkout de `https://git.infra.encit.unam.mx/encit/revista.git`.
- `gitea-registry`: tipo **Username with password**, con username `jenkins` y el token `jenkins-encit-registry` como password. Se usa para el binding `usernamePassword` del paso de publicación y descarga del Registry.
- `gitea-infrastructure-read`: permanece como credencial independiente para el checkout SCM del repositorio de infraestructura con la cuenta Gitea `gitea`.

No se copiaron tokens ni contraseñas a esta documentación.

### Estado y límites

La actualización de las dos credenciales de Jenkins fue confirmada por el administrador. Esto resuelve los IDs y tipos de credencial requeridos por el Jenkinsfile. No demuestra todavía que el job `revista-xitle` se haya guardado, que su agente Docker esté disponible ni que el pipeline se ejecute correctamente.

No se ha ejecutado ningún build, no se ha publicado una imagen nueva y no se han modificado OJS TEST ni PROD. La información anterior de la sección 43 sobre la ausencia de `gitea-registry` y la revisión pendiente de los tipos de credencial queda superada por esta actualización. Antes de ejecutar el pipeline se debe confirmar el estado guardado del job y su configuración SCM; la ejecución autorizada seguirá limitada a build, pruebas de imagen, publicación y archivo del manifiesto, sin despliegue.


## 45. Primer intento de ejecución Jenkins: error de compilación Groovy y corrección reportada

**Fecha:** 2 de diciembre de 2026.

El administrador ejecutó el job persistente `revista-xitle`. Jenkins obtuvo el Jenkinsfile desde `repos/revista/ci/Jenkinsfile` del repositorio Gitea `encit/encit-infrastructure`, pero detuvo la ejecución durante la compilación Groovy, antes de iniciar las etapas del pipeline.

El error reportado fue:

```text
org.codehaus.groovy.control.MultipleCompilationErrorsException
WorkflowScript: 75: unexpected char: '\\'
```

La línea señalada contenía el patrón:

```groovy
grep -Eq '^ARG OJS_VERSION=3\\.5\\.0-6$'
```

El problema se encuentra en el escape de las barras invertidas dentro del texto interpretado por Groovy. El administrador informó que ya modificó la línea 75 para evitar ese problema. La alternativa propuesta fue una comparación literal de línea completa:

```bash
grep -Fqx 'ARG OJS_VERSION=3.5.0-6' Dockerfile
```

### Resultado y alcance

- El build terminó en estado `FAILURE` durante la compilación del Jenkinsfile.
- No se ejecutaron checkout/build/smoke tests/publicación ni se archivó `release-manifest.json`.
- No se publicó una nueva imagen ni se modificó OJS TEST o PROD.
- El administrador reportó haber corregido la línea 75; todavía no se ha compartido el contenido actualizado del Jenkinsfile ni evidencia de que la corrección esté publicada en `main` de Gitea.
- La siguiente ejecución deberá realizarse después de confirmar que el Jenkinsfile corregido está disponible desde la rama `main` del repositorio de infraestructura.

La corrección reportada aún no se considera validada por Jenkins. Esta documentación registra el fallo observado y el cambio informado; no modifica ni sincroniza el repositorio operativo Gitea.


## 46. Segundo intento Jenkins: guard de rama incompatible con Pipeline from SCM

**Fecha:** 2 de diciembre de 2026.

Después de la corrección reportada en la sección 45, el administrador volvió a ejecutar el job persistente `revista-xitle`. Jenkins obtuvo el Jenkinsfile desde `repos/revista/ci/Jenkinsfile` del repositorio Gitea `encit/encit-infrastructure` y realizó correctamente el checkout SCM de la rama `main`.

La consola identificó la revisión de infraestructura `5732e104299b9ddcbd55e0c23045edac00290611`, cuyo mensaje de commit fue «Error de compilación Groovy y corrección reportada». La compilación Groovy ya no falló y el pipeline comenzó a ejecutarse.

### Error observado

La etapa `Guard: main only` terminó inmediatamente con el mensaje:

```text
ERROR: Este pipeline sólo construye y publica desde main.
```

Todas las etapas posteriores —verificación del agente Docker, checkout de la aplicación, validación del contrato, build, smoke tests y publicación/archivo del manifiesto— quedaron omitidas por el fallo previo.

### Análisis

El job está configurado como **Pipeline from SCM**, no como **Multibranch Pipeline**. En este tipo de job, `BRANCH_NAME` no está garantizada como variable de entorno; es una variable característica del contexto Multibranch. Por ello, un guard que dependa exclusivamente de `BRANCH_NAME == 'main'` puede rechazar la ejecución aunque el SCM del job haya obtenido correctamente `main`.

La evidencia de consola demuestra el checkout de `refs/remotes/origin/main`, pero no muestra el valor de `GIT_BRANCH` ni el código exacto del guard ejecutado. La causa es consistente con el tipo de job y debe confirmarse revisando la condición actual del Jenkinsfile.

### Corrección propuesta y alcance

Para este job, el guard debe comprobar la rama usando una referencia disponible en el checkout SCM de Pipeline from SCM —por ejemplo, validar explícitamente `GIT_BRANCH` con el valor esperado `origin/main`— o cambiar el job a Multibranch y conservar entonces `BRANCH_NAME`. No se debe eliminar la protección de rama.

Antes de editar, revisar el bloque completo del guard y las variables disponibles en este job. Después de corregirlo, publicar el Jenkinsfile en `main` de Gitea y volver a ejecutar el job.

- El build terminó en estado `FAILURE` durante el guard de rama.
- No se verificó disponibilidad del agente Docker ni se hizo checkout de la aplicación.
- No se construyó ni publicó imagen y no se archivó `release-manifest.json`.
- No se modificó OJS TEST ni PROD.
- No se ha validado todavía el pipeline completo.

Este registro documenta el segundo fallo observado. No modifica ni sincroniza el repositorio operativo Gitea.


## 47. Tercer intento Jenkins: checkout autenticado pero repositorio de aplicación no encontrado

**Fecha:** 2 de diciembre de 2026.

En el tercer intento del job persistente `revista-xitle`, Jenkins obtuvo el Jenkinsfile desde la rama `main` del repositorio `encit/encit-infrastructure`, revisión `82f5ae5290e30e8f9f70d85de37f650d51843a68`, con mensaje de commit «Cambio del tipo de credencial».

### Avances confirmados

- El guard `Guard: main only` pasó correctamente.
- La etapa `Verify Docker-capable agent` confirmó que el agente dispone de Docker CLI y que `docker info` respondió correctamente.
- En `Checkout application main`, Jenkins reconoció la credencial `gitea-jenkins-app-read` y la utilizó mediante `GIT_ASKPASS`. Ya no apareció la advertencia de credencial inexistente ni el error de autenticación del intento anterior.

### Error observado

El checkout de `https://git.infra.encit.unam.mx/encit/revista.git` terminó con:

```text
remote: Repository not found
fatal: repository 'https://git.infra.encit.unam.mx/encit/revista.git/' not found
```

Las etapas de validación del contrato, build, smoke tests y publicación/archivo del manifiesto quedaron omitidas por el fallo del checkout.

### Diagnóstico y siguiente comprobación

La respuesta «Repository not found» no permite concluir por sí sola que el repositorio haya sido eliminado. Gitea puede devolver esa respuesta cuando una cuenta autenticada no tiene permiso de lectura sobre un repositorio privado; también puede deberse a una ruta, propietario o nombre incorrectos.

El repositorio de aplicación esperado es el privado `encit/revista`, en la URL indicada. La credencial seleccionada ahora sí fue reconocida por Jenkins, pero la consola no demuestra que la cuenta asociada tenga acceso efectivo al repositorio.

Antes de cambiar otra vez el Jenkinsfile o generar tokens, se debe comprobar en la interfaz Gitea, iniciando sesión como la cuenta técnica `jenkins`, si puede abrir exactamente el repositorio `encit/revista`. Si no puede, revisar/asignar a esa cuenta permiso de lectura sobre el repositorio privado. Si sí puede abrirlo, verificar que la credencial Jenkins `gitea-jenkins-app-read` use el usuario correcto y el PAT correspondiente a esa misma cuenta, sin mostrar ni copiar el secreto. No cambiar la URL mientras no se compruebe una discrepancia en el nombre o propietario.

### Resultado y límites

- El guard de rama y la disponibilidad del agente Docker pasaron.
- El checkout de la aplicación falló con «Repository not found».
- No se ejecutó la validación del contrato, no se construyó ni publicó una imagen y no se archivó `release-manifest.json`.
- No se modificó OJS TEST ni PROD.

Este intento confirma el avance de las etapas iniciales, pero no valida todavía el acceso de lectura de la cuenta técnica al repositorio privado ni la construcción/publicación de la imagen. Esta documentación no modifica ni sincroniza el repositorio operativo Gitea.


## 48. Ejecución Jenkins: checkout, build y smoke tests correctos; fallo durante publicación al Registry

**Fecha:** 3 de diciembre de 2026.

En un nuevo intento del job `revista-xitle`, el administrador compartió la salida de las etapas finales. La ejecución avanzó más allá de los bloqueos de checkout y del guard de rama registrados anteriormente.

### Resultados observados

- El pipeline llegó a ejecutar la imagen `git.infra.encit.unam.mx/encit/revista:21ae67c0dbfaf318b012d88f3df514cc1769188c`.
- El smoke test `php -v` respondió con PHP 8.3.37.
- Las comprobaciones de existencia de `/var/www/html/config.TEMPLATE.inc.php` y del directorio `/var/ojs-files` terminaron sin error.
- La etapa `Publish image and archive release manifest` inició el bloque de credenciales del Registry.
- Docker mostró `Login Succeeded` y comenzó el envío al repositorio `git.infra.encit.unam.mx/encit/revista`.

### Fallo observado y diagnóstico pendiente

En la salida compartida aparece:

```text
unauthorized: reqPackageAccess
Login Succeeded
The push refers to repository [git.infra.encit.unam.mx/encit/revista]
...
ERROR: script returned exit code 1
```

El fragmento termina mientras Docker prepara/espera capas y no incluye el mensaje final emitido por `docker push`. Por tanto, se registra un fallo en la etapa de publicación, con una señal de autorización `reqPackageAccess`, pero todavía no se determina si el rechazo corresponde a permisos de escritura del paquete, a la asociación del paquete con el repositorio/propietario o a otra operación de la etapa. El mensaje `Login Succeeded` por sí solo no demuestra que la cuenta tenga autorización para publicar en ese namespace.

Para cerrar el diagnóstico se necesita la continuación íntegra de la consola desde `The push refers to repository` hasta el primer error final de Docker/Jenkins. No compartir tokens, contraseñas ni archivos de configuración.

### Resultado y límites

- Checkout de la aplicación, validaciones previas, build y smoke tests llegaron a completarse.
- La publicación no quedó confirmada; no se dispone de digest OCI ni de evidencia de que el manifiesto `release-manifest.json` se haya archivado.
- El build terminó en estado `FAILURE`.
- No se ejecutó despliegue ni se modificó OJS TEST o PROD.

El aviso de Docker sobre almacenamiento de credenciales en un `config.json` temporal es una advertencia del cliente Docker; el fragmento no permite verificar la limpieza posterior del directorio temporal. Esta documentación registra sólo los resultados visibles y no modifica ni sincroniza el repositorio operativo Gitea.


## 49. Diagnóstico confirmado del rechazo de publicación en Gitea Container Registry

**Fecha:** 3 de diciembre de 2026.

Después del fallo de publicación registrado en la sección 48, se revisaron los registros HTTP del contenedor Gitea `encit-control-platform-gitea-1` en el host TEST. La consulta incluyó los eventos del Registry correspondientes a la ejecución de Jenkins de las 15:51:36 UTC.

### Evidencia del Registry

Gitea registró esta secuencia para la cuenta `jenkins` y el paquete `encit/revista`:

- `GET /v2/` respondió inicialmente `401 Unauthorized`, comportamiento del desafío de autenticación del Registry.
- `GET /v2/token` con `account=jenkins` y alcance `repository:encit/revista:push,pull` respondió `200 OK`.
- Inmediatamente después, varias solicitudes `POST /v2/encit/revista/blobs/uploads/` fueron rechazadas con `401 Unauthorized` en el middleware `packages.reqPackageAccess`.
- Las solicitudes de consulta `HEAD` de capas ya existentes respondieron `200 OK`, pero las solicitudes de inicio de carga de capas fueron rechazadas. No aparece una publicación de manifiesto correspondiente a esta ejecución.

La secuencia confirma que Gitea autentica a la cuenta y emite un token para el alcance solicitado, pero su control de acceso a paquetes deniega las operaciones efectivas de escritura. La respuesta `Login Succeeded` del cliente Docker no equivale a autorización efectiva para publicar.

Como contraste, en un intento anterior del 2 de diciembre de 2026, Gitea registró operaciones de carga de capas y publicación de manifiestos para `encit/revista` con respuestas `201 Created`, seguidas de lecturas correctas. Esa ejecución utilizó la cuenta `gitea`, no la cuenta `jenkins`; por ello demuestra que el Registry y el namespace pueden aceptar publicaciones, pero no valida los permisos de `jenkins`.

### Diagnóstico y siguiente paso

La causa inmediata del fallo de Jenkins queda localizada en la autorización efectiva de escritura de la cuenta `jenkins` sobre el paquete bajo la organización `encit`. Los registros no permiten distinguir si la denegación deriva de la membresía/rol de la cuenta en la organización, de los permisos sobre el repositorio o de la política de acceso del paquete.

Antes de cambiar el Jenkinsfile, generar tokens o modificar permisos, revisar en la interfaz Gitea:

1. Que la cuenta técnica `jenkins` sea miembro de la organización `encit` y cuál sea su rol efectivo.
2. Que esa cuenta tenga permiso de escritura suficiente sobre el repositorio/namespace `encit/revista` y sus paquetes.

No se deben mostrar ni copiar tokens. Una vez comprobada la configuración efectiva, decidir el ajuste mínimo necesario y repetir únicamente la etapa de publicación cuando el usuario lo autorice.

### Resultado y límites

- El checkout, build y smoke tests de la imagen continúan confirmados por la consola de Jenkins.
- La causa inmediata del fallo de push queda confirmada como rechazo de autorización en `packages.reqPackageAccess` para `jenkins`.
- No se publicó el manifiesto de esta ejecución ni se confirmó un digest nuevo.
- No se modificaron credenciales, permisos, Jenkins, paquetes ni servicios OJS.
- No se desplegó ni modificó OJS TEST o PROD.

Este diagnóstico se basa en los registros HTTP del contenedor Gitea compartidos por el administrador. La revisión de membresía y permisos efectivos en la interfaz Gitea queda pendiente.


## 50. Revisión de membresía y equipos de la organización Gitea

**Fecha:** 3 de diciembre de 2026.

El administrador revisó la configuración de la organización `encit` en Gitea y confirmó:

- El equipo `Owners` contiene únicamente a la cuenta `gitea`; su página indica un miembro y dos repositorios.
- No existen otros equipos en la organización.
- El repositorio `encit/revista` aparece entre los repositorios asociados al equipo `Owners`.
- La lista de miembros de la organización muestra únicamente a `gitea`; la cuenta técnica `jenkins` no es miembro.
- La interfaz de acceso al paquete indica que sólo se pueden agregar equipos.

### Diagnóstico actualizado

La cuenta `jenkins` no pertenece a la organización `encit` y, por tanto, no puede recibir acceso al paquete mediante un equipo de esa organización en el estado actual. El equipo `Owners` no es una alternativa apropiada: concede privilegios administrativos y está reservado actualmente a `gitea`.

Este hallazgo concreta la causa probable del rechazo `401` en `packages.reqPackageAccess`: la cuenta técnica que intenta publicar no está incorporada a la organización ni a un equipo con acceso al repositorio/paquete. No se ha probado todavía que añadirla como miembro y asignarla a un equipo de escritura sea suficiente; la autorización efectiva debe verificarse después del ajuste aprobado.

### Siguiente paso propuesto y límites

La opción de mínimo privilegio a evaluar es incorporar `jenkins` como miembro ordinario de `encit` y crear un equipo dedicado de publicación con permiso de escritura únicamente sobre `encit/revista`; después, asignar `jenkins` a ese equipo. No agregar la cuenta al equipo `Owners`. No se realizó ningún cambio en Gitea durante esta revisión.

La aplicación de ese ajuste requiere autorización explícita del administrador. Hasta entonces no repetir el push ni modificar tokens, credenciales, Jenkins o servicios OJS. No se desplegó ni modificó OJS TEST o PROD.

## 51. Equipo Gitea dedicado para publicación del Registry

**Fecha:** 3 de diciembre de 2026.

Después de la autorización del administrador para incorporar la cuenta técnica `jenkins` a la organización `encit` y asignarle permisos mínimos mediante un equipo dedicado, el administrador informó que creó/configuró el equipo `registry-publishers`, agregó la cuenta `jenkins` y asoció el repositorio `encit/revista`.

La configuración reportada del equipo es:

- Nombre: `registry-publishers`.
- Descripción: publicación de imágenes de Revista Xitle.
- Acceso a repositorios: específicos; se agregó únicamente `encit/revista`.
- Código: Leer.
- Paquetes: Escribir.
- Incidencias, Pull Requests, Lanzamientos, Wiki, Proyectos y Acciones: sin acceso.
- Acceso a wiki externa e incidencias externas: Leer.
- No se concedió acceso administrativo ni permiso para crear repositorios.

### Alcance y validación pendiente

La configuración reportada concede lectura del código de aplicación y escritura de paquetes en el repositorio seleccionado, sin conceder escritura del código ni privilegios administrativos. Los permisos de lectura de wiki e incidencias externas no amplían el acceso a las secciones internas del repositorio.

La autorización efectiva del Container Registry todavía debe comprobarse mediante una nueva ejecución del job persistente `revista-xitle`. La prueba autorizada se limita a completar build, smoke tests, publicación de la imagen y archivo de `release-manifest.json`; no incluye despliegue ni cambios en OJS TEST o PROD.

No se documenta todavía un push exitoso, un digest OCI nuevo ni un manifiesto archivado. No se han compartido registros posteriores al cambio de permisos que permitan confirmar que Gitea acepta la escritura de la cuenta `jenkins`.

## 52. Publicación exitosa de imagen OJS y manifiesto desde Jenkins

**Fecha:** 3 de diciembre de 2026.

Después de incorporar la cuenta técnica `jenkins` a la organización Gitea `encit` y asignarle el equipo `registry-publishers` con permiso de escritura en Paquetes para `encit/revista`, se ejecutó nuevamente el job persistente `revista-xitle`.

Jenkins terminó con resultado **SUCCESS**. La salida reportó:

- Commit de aplicación: `21ae67c0dbfaf318b012d88f3df514cc1769188c`.
- Imagen publicada: `git.infra.encit.unam.mx/encit/revista:21ae67c0dbfaf318b012d88f3df514cc1769188c`.
- Digest OCI: `sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.
- `release-manifest.json`: archivado como artefacto de Jenkins.
- Fingerprint del artefacto: generado.

**Resultado:** la ejecución confirma que la cuenta `jenkins` pudo completar la publicación de la imagen en el Container Registry de Gitea y que Jenkins archivó el manifiesto de liberación. Queda resuelto el rechazo previo `unauthorized: reqPackageAccess` para esta ejecución.

Al final de la consola también apareció el mensaje informativo `[Gitea] do not publish assets due to source being no GiteaSCMSource`. No cambió el resultado del pipeline: Jenkins terminó en `SUCCESS` y la etapa reportó explícitamente el archivado del manifiesto y la generación del fingerprint.

### Alcance

Esta ejecución corresponde a construcción, pruebas de humo, publicación de imagen y archivado del manifiesto. No se reportó despliegue ni modificación de OJS TEST o PROD. El digest registrado identifica el artefacto publicado; no implica que se haya descargado o desplegado en producción.

## 53. Despliegue de nueva imagen OJS en TEST

**Fecha:** 3 de diciembre de 2026.

Después de la publicación exitosa registrada en la sección 52, el administrador autorizó desplegar primero en TEST (`pruebas`). Se revisó la configuración del proyecto Compose `/srv/encit/apps/revista/dev/deploy/testing`:

- El servicio web utiliza la variable obligatoria `IMAGE` del archivo local `.env`.
- La referencia anterior del contenedor web era `git.infra.encit.unam.mx/encit/revista@sha256:c4aac4a04211325b13692a72f622cbbf0178653e707f8fbf965cabe9256deda7`.
- La variable `IMAGE` contenía inicialmente la etiqueta local mutable `encit/revista:ojs-3.5.0-6-test`.
- MariaDB conserva la imagen fijada `mariadb:11.8.9@sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`.

### Cambio aplicado y resultado reportado

Se sustituyó únicamente el valor `IMAGE` de `.env` por la referencia inmutable publicada por Jenkins:

```text
git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13
```

El administrador compartió esta salida:

- `docker compose pull web`: descarga de la imagen completada (`Pulled`).
- `docker compose config --quiet`: terminó sin error.
- `docker compose up -d --no-deps --force-recreate web`: terminó correctamente y reportó `Container encit-revista-test-web-1 Started`.

### Alcance y estado de validación

- Se actualizó/recreó exclusivamente el servicio web de OJS en TEST.
- No se recreó ni modificó el servicio MariaDB; no se reportaron cambios a sus datos ni a los volúmenes persistentes.
- No se modificó PROD, DNS, firewall, proxy ni Jenkins.
- No se ejecutaron migraciones ni tareas de instalación de OJS.
- La salida confirma descarga y arranque del contenedor con la nueva referencia; no incluye una comprobación posterior de disponibilidad HTTP ni evidencia de que OJS haya completado su inicialización.

El digest nuevo queda desplegado en el contenedor web de TEST según la operación reportada. La validación funcional posterior permanece pendiente. Este despliegue no autoriza ni implica la promoción a PROD.

### Confirmación funcional posterior

Después del despliegue, el administrador confirmó que `https://xitle.test.encit.unam.mx/` funciona correctamente. Con esta prueba reportada se da por validado funcionalmente el servicio OJS en TEST con el digest indicado en esta sección.

La confirmación corresponde únicamente al entorno TEST; no representa autorización ni validación de un despliegue en PROD.

## 54. Preparación de promoción de OJS a PROD (sin ejecutar)

**Fecha:** 3 de diciembre de 2026.

Después de desplegar la imagen en TEST y recibir la confirmación del administrador de que `https://xitle.test.encit.unam.mx/` funciona correctamente, se prepara la promoción controlada a PROD. Esta sección registra el candidato y los pasos/condiciones previos; **no autoriza ni registra un despliegue en producción**.

### Artefacto candidato

- Aplicación: OJS `3.5.0-6`.
- Repositorio de aplicación: `encit/revista`.
- Commit de aplicación: `21ae67c0dbfaf318b012d88f3df514cc1769188c`.
- Referencia inmutable: `git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.
- El mismo digest fue publicado por Jenkins, descargado y desplegado en TEST; el administrador confirmó el funcionamiento de la URL de TEST.

### Configuración de PROD conocida

- Host: `produccion`, VLAN 51, dirección `10.129.101.2`.
- Ruta efectiva del proyecto Compose en el host: pendiente de confirmar antes de operar.
- Compose versionado en Gitea: `repos/revista/deploy/production/docker-compose.yml`.
- Plantilla versionada: `repos/revista/deploy/production/.env.example`.
- Directorios persistentes previstos para MariaDB, configuración y caché: `/srv/encit/data/revista/prod/{mariadb,config,cache}`.
- Directorios persistentes previstos para archivos privados y públicos: `/data/encit/data/revista/prod/{files,public}`.
- Imagen MariaDB fijada en Compose: `mariadb:11.8.9@sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`.
- La red externa de publicación prevista es `encit_prod_edge`; MariaDB y los procesos worker/scheduler deben permanecer en la red interna de OJS, sin publicar el puerto 3306.
- El proxy de producción ya tiene configurado el upstream `revista-prod-web`; el HTTPS público puede responder 503 mientras el upstream no exista.

### Discrepancia que debe resolverse antes de PROD

La plantilla `repos/revista/deploy/production/.env.example` se documentó previamente con el digest anterior `sha256:c4aac4a04211325b13692a72f622cbbf0178653e707f8fbf965cabe9256deda7`. Por tanto, antes de la promoción se debe actualizar y revisar la referencia `OJS_IMAGE` en la fuente operativa Gitea `encit/encit-infrastructure` para que apunte al digest candidato de esta sección. Esa actualización requiere autorización operativa específica y no se ha realizado como parte de esta preparación. El `.env` real de PROD debe configurarse localmente con valores propios y secretos; no copiar el `.env` de TEST ni publicar sus valores.

### Secuencia propuesta para la ventana de promoción

1. Confirmar el estado actual de PROD y el alcance de la ventana: contenedores, proyecto Compose, rutas, permisos, configuración OJS existente y estado del proxy. No asumir que el estado reportado en una revisión anterior sigue vigente.
2. Revisar en Gitea `main` el Compose de producción, `.env.example` y el Jenkinsfile; verificar que el Compose resuelva la imagen web, worker y scheduler al mismo digest candidato y conserve MariaDB fijada, redes y montajes previstos.
3. Verificar que existan respaldos recuperables y recientes de cualquier base de datos, configuración y archivos de OJS que ya existan en PROD. Si PROD está vacío, confirmar explícitamente ese estado antes de inicializarlo. No borrar ni sobrescribir datos.
4. Preparar el `.env` local de PROD con URL pública, credenciales exclusivas de producción, rutas persistentes, SMTP y `OJS_IMAGE` fijado al digest candidato. Mantenerlo protegido y no mostrar secretos.
5. Validar `docker compose config --quiet` sin iniciar servicios; revisar que la resolución de imágenes sea la esperada y que MariaDB no tenga puertos publicados.
6. En la ventana autorizada, descargar las imágenes y aplicar únicamente el alcance aprobado. No ejecutar migraciones, instalador, tareas de scheduler ni inicialización de credenciales administrativas sin autorización y plan específicos.
7. Validar el arranque y la integración con el proxy; después realizar una comprobación funcional de la URL pública y registrar resultados.
8. Documentar resultados y cualquier desviación en esta rama PR. No fusionar el PR.

### Límites de esta preparación

- No se modificó el host `produccion`, su `.env`, sus directorios, contenedores, redes, proxy, DNS ni firewall.
- No se modificó el Compose ni `.env.example` de Gitea en esta etapa.
- No se copiaron la base de datos, configuración, archivos ni secretos de TEST a PROD.
- No se ejecutaron descargas de imágenes en PROD, `docker compose up`, migraciones ni instalación de OJS.
- La promoción permanece pendiente de revisar el estado actual del host, resolver la referencia antigua en la fuente operativa y recibir autorización explícita para ejecutar el despliegue.


## 55. Preflight inicial del host PROD para primera instalación OJS

**Fecha:** 3 de diciembre de 2026.

El administrador ejecutó un preflight de sólo lectura en el host `produccion` para preparar la primera instalación de OJS. Se confirma expresamente que PROD no tiene OJS instalado; no se trata de una actualización de una instancia existente como en TEST.

### Estado del host y plataforma

- Host: `produccion`, Debian GNU/Linux 13 (trixie).
- Docker Engine cliente/servidor: `29.7.2`; Docker Compose: `v5.5.0`.
- El único proyecto Compose activo es `encit-production-platform`, con archivo `/srv/encit/platform/production/docker-compose.yml` y un único servicio `proxy`.
- El único contenedor reportado es `encit-production-platform-proxy-1`, imagen `nginx:1.30.4`, activo y publicando TCP 80/443.
- No se reportaron contenedores OJS ni MariaDB.
- Existe la red Docker `encit_prod_edge`, bridge, subnet `172.18.0.0/16`.
- Los puertos TCP 80, 443 y 22 están en escucha; no se reportaron otros puertos en escucha.

### Almacenamiento y directorios persistentes

- `/`: ext4, 415 GB, aproximadamente 390 GB disponibles.
- `/data`: ext4, 66 TB, aproximadamente 62 TB disponibles.
- Los directorios previstos existen y aparecen vacíos en la inspección de primer nivel (4 KiB cada uno):
  - `/srv/encit/data/revista/prod/mariadb`
  - `/srv/encit/data/revista/prod/config`
  - `/srv/encit/data/revista/prod/cache`
  - `/data/encit/data/revista/prod/files`
  - `/data/encit/data/revista/prod/public`
- MariaDB: UID:GID numérico `999:999`, modo `750`. El host resuelve localmente el GID 999 como `systemd-journal`; esto es una etiqueta local y no cambia la identidad numérica. No se modificaron propietarios ni permisos.
- Directorios OJS: UID:GID `33:33` (`www-data`), modo `750`.

### Compose y preparación de OJS

- El único Compose encontrado bajo `/srv/encit/platform/production` es el de la plataforma/proxy.
- No se encontró un Compose de OJS instalado en el host bajo `/srv/encit` (excluyendo el árbol de datos).
- La estructura local de producción contiene el Compose del proxy, una copia de respaldo, configuración Nginx, scripts y unidades systemd de Certbot; no se reportó un proyecto Compose de Revista Xitle.
- El preflight no descargó imágenes, no creó ni inició servicios, no alteró archivos, permisos, redes, proxy, DNS ni firewall.

### Conclusión y pendientes

PROD está preparado a nivel de host, red perimetral y creación previa de directorios vacíos, pero **OJS y MariaDB aún no están desplegados**. La primera instalación requerirá preparar el proyecto Compose OJS en una ruta local que deberá confirmarse, configurar un `.env` exclusivo de PROD y generar la configuración inicial de OJS con secretos propios; no se debe reutilizar la configuración ni los datos de TEST.

Antes de ejecutar la instalación deben revisarse los manifiestos operativos versionados en Gitea `encit/encit-infrastructure` y resolver la discrepancia ya registrada en la sección 54: la plantilla `.env.example` todavía referencia el digest anterior `sha256:c4aac4a04211325b13692a72f622cbbf0178653e707f8fbf965cabe9256deda7`, mientras que el candidato probado funcionalmente en TEST es `sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`. Cualquier modificación de la fuente operativa Gitea o del host requiere autorización específica.

No se inicializó MariaDB, no se generó `config.inc.php`, no se ejecutó el instalador OJS ni se creó una cuenta administrativa. La promoción/primera instalación continúa sin ejecutar y requiere autorización explícita.

## 56. Corrección local del digest candidato en la plantilla PROD

**Fecha:** 3 de diciembre de 2026.

Durante la revisión de los manifiestos operativos del repositorio Gitea `encit/encit-infrastructure`, se confirmó que el Compose de producción consume la variable obligatoria `OJS_IMAGE` en los servicios `web`, `worker` y `scheduler`. Los tres servicios comparten la misma referencia, por lo que no fue necesario modificar el Compose.

El administrador actualizó localmente, en el checkout de Gitea `main` (HEAD `82f5ae5290e30e8f9f70d85de37f650d51843a68`), únicamente la línea `OJS_IMAGE` de `repos/revista/deploy/production/.env.example`:

- Referencia anterior: `git.infra.encit.unam.mx/encit/revista@sha256:c4aac4a04211325b13692a72f622cbbf0178653e707f8fbf965cabe9256deda7`.
- Referencia nueva: `git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.

La nueva referencia corresponde a la imagen OJS 3.5.0-6 publicada por Jenkins y desplegada funcionalmente en TEST, según las secciones 52 y 53.

### Validación y estado de publicación

El administrador compartió el diff que muestra exclusivamente la sustitución de esa línea. `git diff --check` terminó sin reportar errores y `git status` mostró únicamente `repos/revista/deploy/production/.env.example` como modificado.

Al momento de esta documentación, el cambio permanece **local y sin commit ni push** en Gitea; por tanto, la rama remota `main` todavía no debe considerarse actualizada. No se ha reportado una validación de `docker compose config --quiet` con la plantilla corregida.

No se modificó el Compose, el archivo `.env` real de PROD, el host `produccion`, los servicios, los volúmenes ni la configuración de TEST. No se descargaron imágenes ni se inició la primera instalación de OJS en PROD. La discrepancia registrada en la sección 54 sólo quedará resuelta en la fuente operativa remota cuando el cambio local sea validado y publicado con autorización.

## 57. Validación y publicación del digest corregido en Gitea

**Fecha:** 3 de diciembre de 2026.

El administrador autorizó validar la plantilla de producción y publicar el cambio puntual en la rama `main` del repositorio operativo Gitea `encit/encit-infrastructure`.

### Validación previa

En el checkout `/home/administrador/repos/encit-infrastructure` del host TEST se confirmó:

- Rama activa: `main`.
- HEAD local y `origin/main` sincronizados antes del cambio, en `82f5ae5290e30e8f9f70d85de37f650d51843a68`.
- Único archivo modificado: `repos/revista/deploy/production/.env.example`.
- La variable `OJS_IMAGE` contiene exactamente `git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.
- `git diff --check` terminó sin errores.
- El Compose `repos/revista/deploy/production/docker-compose.yml` no presentó diferencias.
- `docker compose --env-file repos/revista/deploy/production/.env.example -f repos/revista/deploy/production/docker-compose.yml config --quiet` terminó correctamente.

La validación se realizó con la plantilla de ejemplo; no se mostró ni modificó el archivo `.env` real de PROD.

### Publicación en Gitea

Con autorización expresa del administrador, se creó y publicó el commit:

- Commit: `f83f0e6`.
- Mensaje: `fix(revista): actualizar digest OJS de producción`.
- Archivo modificado: únicamente `repos/revista/deploy/production/.env.example`.
- Cambio: una línea sustituida; una inserción y una eliminación.
- Push: `main -> main` completado correctamente.

La verificación posterior confirmó que HEAD local, `origin/main` y `origin/HEAD` apuntan a `f83f0e6`, con estado `## main...origin/main` y sin cambios pendientes reportados.

### Alcance y límites

La fuente operativa Gitea ya contiene la referencia inmutable de la imagen OJS 3.5.0-6 que fue publicada por Jenkins y validada funcionalmente en TEST. La discrepancia de digest de la plantilla de PROD queda resuelta.

No se desplegó OJS en PROD, no se descargaron imágenes en ese host, no se creó ni inició MariaDB, no se generó `config.inc.php`, no se ejecutó el instalador ni se modificaron datos, directorios, proxy, DNS o firewall. PROD continúa pendiente de su primera instalación, su configuración exclusiva y la autorización específica de despliegue.

## 58. Parámetros SMTP incorporados a la configuración local de PROD

**Fecha:** 3 de diciembre de 2026.

El administrador confirmó que incorporó al archivo local `/srv/encit/apps/revista/prod/.env` los parámetros de conexión SMTP previstos para la cuenta institucional provisional `por_definir@encit.unam.mx`, cuyo servicio de correo se proporcionará mediante Gmail para universidades.

Los parámetros no secretos configurados son:

- Servidor SMTP: `smtp.gmail.com`.
- Puerto: `587`.
- Seguridad: STARTTLS/TLS.
- Usuario y dirección remitente previstos: `por_definir@encit.unam.mx`.

La contraseña SMTP permanece vacía/pendiente de provisión. Por tanto, estos valores registran la configuración prevista, pero **no acreditan que la autenticación o el envío de correo estén operativos**. No se documenta ninguna contraseña, token ni secreto.

### Evidencia y alcance

El administrador compartió la confirmación del script de incorporación de parámetros y la salida:

```text
Parámetros SMTP incorporados; contraseña pendiente.
-rw------- 600 root:root /srv/encit/apps/revista/prod/.env
```

Esto confirma la incorporación de los parámetros y que el archivo real conserva permisos `0600`, propietario y grupo `root:root`.

No se generó `config.inc.php`, no se probó la autenticación SMTP ni el envío de mensajes, y no se inició ni modificó ningún servicio o contenedor en PROD. Antes de generar la configuración OJS deberá adaptarse/verificarse el generador para mapear los nombres de variables de PROD y los campos SMTP de OJS; la generación deberá esperar a que exista una credencial válida y se haya definido el mecanismo de autenticación admitido por la cuenta de Google Workspace.

## 59. Descarga autorizada de imagen y cuenta SMTP temporal para la primera instalación PROD

**Fecha:** 3 de diciembre de 2026.

Para completar la primera instalación productiva de OJS 3.5.0-6, el administrador confirmó que el archivo local `/srv/encit/apps/revista/prod/.env` ya contiene los parámetros SMTP de una cuenta institucional temporal de Google Workspace. La cuenta definitiva `por_definir@encit.unam.mx` será incorporada posteriormente, cuando quede autorizada.

### Configuración SMTP temporal reportada

- Servidor: `smtp.gmail.com`.
- Puerto: `587`.
- Seguridad: TLS/STARTTLS.
- Usuario y remitente temporal: `alan.gil@encit.unam.mx`.
- Contraseña de aplicación: definida en el archivo local protegido; no se registra ni se reproduce en esta documentación.

El administrador confirmó que el procedimiento de actualización terminó correctamente y conservó el archivo `.env` con propietario `root:root` y permisos `0600`. La disponibilidad efectiva de autenticación y envío SMTP todavía no se ha probado.

### Imagen OJS y autorización

Se confirmó en el entorno PROD la referencia inmutable:

```text
git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13
```

El administrador autorizó expresamente descargar únicamente esa imagen en el host `produccion`, para disponer del template oficial `config.TEMPLATE.inc.php` y continuar la preparación de la configuración inicial.

**Descarga confirmada en `produccion` el 3 de diciembre de 2026.** `docker pull` terminó correctamente y el registro reportó `Status: Downloaded newer image` junto con el digest esperado `sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`. La descarga no inició contenedores de servicio ni modificó la base de datos.

### Alcance y límites

- La cuenta temporal sustituye provisionalmente a la cuenta prevista `por_definir@encit.unam.mx`; su reemplazo posterior requerirá actualizar la configuración SMTP de OJS.
- No se documenta ni almacena ninguna contraseña de aplicación.
- La autorización de descarga no incluye iniciar servicios, crear/inicializar MariaDB, generar `config.inc.php`, ejecutar el instalador OJS, crear cuentas administrativas ni efectuar migraciones.
- No se han validado todavía autenticación SMTP ni envío de correo.
- La imagen candidata es la misma referencia publicada por Jenkins y desplegada funcionalmente en TEST, según las secciones 52 y 53; su descarga en PROD no equivale a desplegar OJS.

La primera instalación productiva continúa pendiente de preparar y validar la configuración OJS y de recibir autorización específica para iniciar los servicios.

## 60. Template OJS 3.5.0-6 inspeccionado en PROD: directivas SMTP disponibles

**Fecha:** 3 de diciembre de 2026.

Tras descargar la imagen productiva fijada por digest, se creó un contenedor temporal con `docker create` únicamente para copiar `/var/www/html/config.TEMPLATE.inc.php`. La extracción terminó correctamente (21.3 kB); el procedimiento informó la limpieza del contenedor temporal.

La inspección de la sección `[email]` del template confirmó estas directivas:

- Activas: `default`, `sendmail_path`, `require_validation`, `validation_timeout`.
- Comentadas y disponibles: `smtp`, `smtp_server`, `smtp_port`, `smtp_auth`, `smtp_username`, `smtp_password`, `smtp_suppress_cert_check`, `allow_envelope_sender`, `default_envelope_sender`, `force_default_envelope_sender`, `force_dmarc_compliant_from`, `dmarc_compliant_from_displayname`.

Esto confirma que el template de la imagen incluye las directivas necesarias para configurar SMTP autenticado y remitente predeterminado. La inspección no valida por sí misma la autenticación TLS con Google ni el envío de mensajes.

**Estado:** inspección de template completada. Todavía no se ha generado `config.inc.php`, iniciado OJS/MariaDB ni probado SMTP. El generador existente requiere adaptación para aceptar `OJS_IMAGE` y las variables SMTP productivas, conservando el comportamiento de TEST.


## 61. Adaptación local del generador para TEST y PROD

**Fecha:** 3 de diciembre de 2026.

Se adaptó localmente `deploy/scripts/generate-config.sh` en el checkout de Gitea `encit/revista`, sin publicar cambios en ese repositorio. La modificación permite seleccionar la referencia de imagen según el entorno:

- TEST continúa usando `IMAGE`.
- PROD usa `OJS_IMAGE`.
- El generador exige que se defina exactamente una de las dos variables.
- La inspección de la imagen local y la creación del contenedor temporal para extraer `config.TEMPLATE.inc.php` usan la referencia seleccionada.

Para PROD se añadieron requisitos de SMTP autenticado: `SMTP_SECURITY=tls`, `SMTP_USERNAME`, `SMTP_PASSWORD` y `SMTP_FROM_ADDRESS`. La configuración generada activa `smtp_auth`, usuario y contraseña SMTP, `default_envelope_sender` y `force_default_envelope_sender=On`. Los valores sensibles no se incorporan a esta documentación.

**Validación local reportada:** sintaxis Bash y Python correctas. La inspección del archivo confirmó la selección TEST/PROD, la referencia de imagen aplicada a Docker y las directivas SMTP productivas. SHA-256 del archivo modificado: `8dab08ef9ad01736c1c50f672773fbd2ad26cf80a68b0ef1c1d5ae26db938275`.

**Alcance:** sólo se modificó el archivo local del checkout de Gitea. No se ejecutó el generador, no se creó ni modificó `config.inc.php`, no se inició ningún servicio y no se probó SMTP. El cambio local todavía no está publicado en Gitea.



## 62. Generación de configuración OJS en PROD (3-dic-2026)

Se ejecutó en el host `produccion` el generador instalado en
`/srv/encit/apps/revista/prod/generate-config.sh`, usando el archivo
`.env` local de PROD. El administrador confirmó:

- `config.inc.php` creado de forma exclusiva; no se sobrescribió una
  configuración previa.
- Se preservó el template oficial incluido en la imagen OJS seleccionada y
  se aplicaron las directivas acordadas.
- Se generaron los secretos de aplicación sin mostrarlos ni incorporarlos
  a la documentación.
- `installed=Off` y `sandbox=Off`.
- Los ejecutores integrados de tareas y trabajos quedaron desactivados.

La imagen seleccionada fue
`git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.
La configuración SMTP productiva usa el host `smtp.gmail.com`, puerto 587
y autenticación TLS; no se documentan usuario ni contraseña.

**Alcance y estado:** se generó únicamente el archivo de configuración. Esta
acción no inició contenedores OJS, MariaDB, worker ni scheduler; tampoco
completó el instalador web ni validó el envío/autenticación SMTP. El generador
adaptado permanece como cambio local no publicado en Gitea `encit/revista`.

## 63. Validación de configuración y preflight de arranque PROD (3-dic-2026)

Después de generar `config.inc.php`, el administrador ejecutó una validación
estática en `produccion` sin iniciar los servicios del proyecto:

- El archivo existe en `/srv/encit/data/revista/prod/config/config.inc.php`,
  con propietario `www-data:www-data` y modo `0640`.
- La imagen OJS fijada por digest ejecutó `php -l` en un contenedor aislado,
  sin red; PHP informó `No syntax errors detected`.
- `docker compose config --format json`, usando el `.env` real y sin imprimir
  sus valores, validó los cuatro servicios esperados: `db`, `web`,
  `worker` y `scheduler`.
- Las referencias de imagen OJS y MariaDB coincidieron con los digests aprobados.
- En `web`, `worker` y `scheduler`, `config.inc.php` está montado
  exactamente una vez y como solo lectura.
- Las redes fueron verificadas: `web` usa `ojs_internal` y
  `encit_prod_edge`; `db`, `worker` y `scheduler` usan únicamente
  `ojs_internal`.

**Resultado:** validación satisfactoria, sin discrepancias reportadas. El
contenedor temporal utilizado para revisar la sintaxis PHP no equivale a iniciar
los servicios del Compose. No se inició MariaDB, OJS web, worker ni scheduler;
no se ejecutó el instalador web ni se probó SMTP.

### Secuencia propuesta para el arranque inicial (pendiente de autorización)

1. Iniciar únicamente `db` y esperar su estado saludable.
2. Iniciar únicamente `web`; comprobar el acceso al instalador mediante
   `https://xitle.encit.unam.mx`.
3. Completar manualmente el instalador OJS. No iniciar worker ni scheduler
   durante la instalación.
4. Después de confirmar la instalación, revisar y autorizar por separado el
   inicio de `worker` y `scheduler`.

No usar `docker compose up -d` sin especificar servicios: iniciaría también
los procesos worker/scheduler antes de completar la instalación. Esta secuencia
es una preparación, no una autorización para iniciar servicios.


## 64. Inicio exclusivo de MariaDB en PROD (3-dic-2026)

Después de la autorización explícita del administrador para iniciar únicamente
el servicio `db`, se ejecutó en `produccion`:

```bash
docker compose --env-file .env -f compose.yaml up -d db
```

Docker descargó la imagen fijada
`mariadb:11.8.9@sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`,
creó la red interna `encit-revista-prod_ojs_internal` y creó el contenedor
`encit-revista-prod-db-1`. La comprobación posterior del estado reportó:

```text
running healthy
```

**Resultado:** MariaDB PROD está en ejecución y su healthcheck está saludable.

**Alcance:** sólo se inició `db`. No se iniciaron `web`, `worker` ni
`scheduler`; no se abrió el instalador OJS, no se crearon cuentas
administrativas ni se probó SMTP. El siguiente paso requiere autorización
independiente para iniciar únicamente `web`.


## 65. Inicio de OJS web en PROD (3-dic-2026)

Después de que MariaDB alcanzó el estado `running healthy`, el administrador
autorizó iniciar únicamente el servicio `web` en el proyecto
`encit-revista-prod`. En el host `produccion` ejecutó:

```bash
docker compose --env-file .env -f compose.yaml up -d web
```

Compose reportó:

```text
[+] up 2/2
✔ Container encit-revista-prod-db-1 Healthy
✔ Container encit-revista-prod-web-1 Started
```

**Resultado:** el contenedor de OJS web fue iniciado y MariaDB permaneció
saludable durante la operación. Esta salida confirma el inicio del contenedor,
pero no acredita todavía que la aplicación responda por HTTPS, que el instalador
esté accesible ni que la instalación OJS haya sido completada.

**Alcance:** sólo se inició `web`; `worker` y `scheduler` permanecen
detenidos. No se ejecutó el instalador, no se creó una cuenta administrativa
ni se validó SMTP. La siguiente comprobación pendiente es acceder a
`https://xitle.encit.unam.mx` y confirmar la respuesta de OJS/instalador
antes de autorizar cualquier otro servicio.


## 66. Diagnóstico inicial del HTTP 503 entre el proxy PROD y OJS (3-dic-2026)

Después del inicio autorizado de los servicios `db` y `web`, el acceso público a
`https://xitle.encit.unam.mx/` devolvió una página `503 Service Temporarily
Unavailable` de Nginx. Se realizaron comprobaciones de sólo lectura en
`produccion`:

- Los logs de `encit-revista-prod-web-1` mostraron el arranque normal de
  Apache 2.4.71 con PHP 8.3.37.
- El estado del contenedor web fue reportado como
  `status=running`, `health=sin-healthcheck`, `exit=0`.
- Una solicitud HTTP a `http://127.0.0.1/` desde el propio contenedor web
  devolvió `HTTP/1.1 302 Found` y cuerpo de respuesta. Esto confirma que
  Apache/OJS atiende una solicitud local, pero no valida la comunicación
  desde el proxy ni el acceso público.
- La configuración efectiva de Nginx declara
  `error_log /var/log/nginx/error.log warn;`. Se comprobó que ese archivo
  es un enlace simbólico a `/dev/stderr`.
- Una consulta a los logs Docker del proxy, limitada a los últimos 30 minutos
  y filtrada por mensajes típicos de fallo de upstream/conexión, no devolvió
  coincidencias.
- En el access log se observaron solicitudes externas automatizadas con
  formatos ajenos a HTTP y método `CONNECT`, ambas rechazadas con HTTP 400.
  Esos registros no explican el 503 de Xitle.

**Estado del diagnóstico:** no se ha identificado todavía la causa raíz del
503. La evidencia apunta a que el proceso web responde localmente, pero aún no
se ha comprobado la resolución/conectividad del upstream desde el contenedor
proxy. La ausencia de coincidencias en el filtro de logs no demuestra que el
proxy pueda alcanzar OJS.

**Alcance:** las comprobaciones fueron de sólo lectura. No se modificaron
Nginx, redes Docker, DNS, firewall ni Compose; tampoco se reiniciaron
contenedores. Los servicios `worker` y `scheduler` continúan sin
autorización de inicio y no deben arrancarse durante este diagnóstico.


## 67. Evolución del pipeline Jenkins: publicación de imagen OJS por digest (2–3-dic-2026)

Esta sección actualiza el diseño inicial con los cambios efectivamente versionados en el repositorio maestro Gitea `encit/encit-infrastructure` y el resultado reportado del job Jenkins `revista-xitle`. La fuente operativa del Jenkinsfile y de los manifiestos Compose es Gitea; este documento GitHub registra la evidencia y no sustituye esos archivos.

### Commits de infraestructura registrados

Los siguientes commits forman la secuencia observada en la rama `main` de Gitea `encit/encit-infrastructure`:

| Commit | Cambio |
|---|---|
| `38537b1fe16d2416c596c72e16f16ef9b81d4992` | Alineó las referencias de imagen de DEV y TEST con la variable única `OJS_IMAGE`, eliminando la composición de `REGISTRY` + `IMAGE_TAG`. |
| `4d229639c919503ec33747fa79db93af98a244ef` | Replanteó el contrato PROD y el Jenkinsfile: pipeline limitado a `main`, checkout independiente del repositorio de aplicación, build, smoke tests, publicación, recuperación del digest y archivo del manifiesto de release. |
| `5732e104299b9ddcbd55e0c23045edac00290611` | Corrigió la validación literal de `ARG OJS_VERSION=3.5.0-6` para evitar el problema de compilación/validación Groovy observado. |
| `ff4f644a5e0ac1f4b680ae01bb1923dc71b2814e` | Ajustó la detección de rama en Jenkins multibranch mediante `env.GIT_BRANCH`, aceptando `main` y `origin/main`. |
| `82f5ae5290e30e8f9f70d85de37f650d51843a68` | Cambió la credencial de lectura del checkout de aplicación a `gitea-jenkins-app-read`. |
| `f83f0e64ecab8ecdfd104fbf713bc8c723883ccf` | Actualizó la referencia de imagen del contrato PROD al digest publicado por el pipeline. |

La rama `main` del repositorio maestro quedó en el commit `f83f0e6` y el checkout local reportado estaba sincronizado con `origin/main`. Los IDs de credenciales se documentan sólo como identificadores; no se registran sus valores.

### Comportamiento del Jenkinsfile versionado

El pipeline dejó de implementar el flujo propuesto originalmente de despliegues automáticos DEV/TEST/PROD por ramas. La versión documentada construye y publica desde `main`; no despliega servicios en los hosts.

Sus etapas principales son:

1. Rechazar ramas distintas de `main` (con detección compatible con el nombre de rama que entrega Jenkins multibranch).
2. Verificar Docker CLI y daemon.
3. Hacer checkout independiente de Gitea `encit/revista`, rama `main`, usando la credencial de sólo lectura `gitea-jenkins-app-read`.
4. Validar la presencia de Dockerfile e INI PHP y la versión declarada `OJS_VERSION=3.5.0-6`.
5. Construir la imagen usando el árbol del repositorio de aplicación como contexto.
6. Ejecutar smoke tests de imagen: versión PHP, presencia de `config.TEMPLATE.inc.php` y directorio `/var/ojs-files`.
7. Autenticarse al Container Registry con la credencial `gitea-registry`, configuración Docker temporal y envío de contraseña por entrada estándar.
8. Publicar y volver a descargar la imagen etiquetada con el SHA del commit de aplicación; inspeccionar y validar el digest del repositorio esperado.
9. Generar `release-manifest.json` con repositorio/rama/commit de aplicación, repositorio/tag/digest de imagen y número de build Jenkins; archivarlo con fingerprint.

El manifiesto de release es la evidencia prevista para relacionar el artefacto con el commit fuente. En la evidencia compartida para esta actualización no se incluyó su contenido, por lo que no se fija aquí el SHA exacto de aplicación consumido por ese build.

### Contrato de imagen y Compose PROD

La imagen se publica bajo el namespace institucional:

```text
git.infra.encit.unam.mx/encit/revista@sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13
```

El commit `f83f0e6` actualizó `repos/revista/deploy/production/.env.example` para fijar ese digest en `OJS_IMAGE`. El Compose PROD mantiene MariaDB `11.8.9` fijada por digest, monta `config.inc.php` en sólo lectura y mantiene los directorios persistentes de archivos y datos públicos en `/data/encit/data/revista/prod/{files,public}`. El worker y scheduler se conectan únicamente a la red interna `ojs_internal`; no se conectan a `encit_prod_edge`.

La referencia anterior del archivo de ejemplo PROD fue sustituida por el digest anterior. No debe confundirse la actualización del contrato versionado con una operación de despliegue: el pipeline no ejecuta Compose en TEST ni PROD.

### Resultado observado y límites

El usuario reportó el job Jenkins `revista-xitle` con resultado `SUCCESS`. El job completó las fases de build, smoke tests, push, pull, inspección del digest y archivo del manifiesto. El digest resultante coincide con el fijado posteriormente en el contrato PROD: `sha256:f023a639a7aa3a1653ed14d87061ad3400c2babc5f37b9daa97d1596d14b4a13`.

No se dispone en esta evidencia del log íntegro ni del contenido del manifiesto para atribuir ese build a un SHA específico del Jenkinsfile o del repositorio de aplicación. Por ello, se documenta el resultado del job y el digest observado, sin inferir esos identificadores.

**Separación de responsabilidades:** este pipeline construye y publica un artefacto; no despliega OJS, no inicia/recrea contenedores, no ejecuta migraciones de base de datos y no otorga aprobación para cambios operativos. La descarga posterior de la imagen en PROD y las operaciones de instalación se registran en las secciones posteriores de este documento y en la documentación de validación correspondiente.

