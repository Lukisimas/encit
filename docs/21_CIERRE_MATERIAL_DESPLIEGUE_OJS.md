# Cierre y versionado del material de despliegue de Revista Xitle

**Fecha de revisión:** 3 de diciembre de 2026  
**Repositorio de aplicación:** Gitea `encit/revista`  
**Rama local inspeccionada:** `feature/ojs-3.5-dockerfile`  
**HEAD local inspeccionado:** `1caef74409164b8d825a6a8552c7312c3d03f784`  
**Rama remota de aplicación:** `origin/main`  
**HEAD remoto observado:** `21ae67c0dbfaf318b012d88f3df514cc1769188c`  
**Repositorio documental:** GitHub `Lukisimas/encit`

## 1. Objetivo

Cerrar la preparación del material de despliegue de OJS en el repositorio de aplicación, manteniendo separados los entornos TEST y PROD, excluyendo secretos y respaldos, y documentando el ciclo de preparación inicial, instalación y operación.

Esta revisión documental no autoriza ni ejecuta despliegues, reinicios, migraciones, cambios de DNS, firewall o modificaciones de producción.

## 2. Estado de Git observado

En el clon local de `encit/revista`:

- La rama `feature/ojs-3.5-dockerfile` estaba en `1caef74409164b8d825a6a8552c7312c3d03f784`.
- La rama local no tenía upstream configurado.
- `origin` apuntaba a `https://git.infra.encit.unam.mx/encit/revista.git`.
- El único branch remoto enumerado era `origin/main`, en `21ae67c0dbfaf318b012d88f3df514cc1769188c`.
- La rama local `main` estaba cuatro commits detrás de `origin/main`; la historia de la imagen OJS ya se había integrado mediante el PR #1 de Gitea.
- Los cinco archivos de despliegue listados en la sección 3 aparecían sin seguimiento de Git.

No se debe volver a publicar la implementación del Dockerfile por el mero hecho de incorporar el material `deploy/`: la imagen endurecida ya está integrada en `origin/main`.

## 3. Material local pendiente de versionado

Los archivos candidatos observados fueron:

- `deploy/README.md`
- `deploy/testing/compose.yaml`
- `deploy/testing/.env.example`
- `deploy/production/.env.example`
- `deploy/scripts/generate-config.sh`

También existían respaldos `.bak-*` en el árbol de trabajo. Se excluyen del conjunto candidato y deben conservarse localmente hasta que el administrador determine lo contrario.

El archivo real `deploy/testing/.env` no estaba versionado y la regla `.gitignore` `.env` lo excluía. Debe permanecer fuera del repositorio. La misma regla aplica a los archivos reales de entorno PROD y a cualquier secreto, configuración generada o dato persistente.

## 4. Evidencia de TEST

### 4.1 Compose

El archivo local `deploy/testing/compose.yaml` tenía SHA-256:

```text
4bae4c06c557f4499d3981f82148f0fcc22ef086863d82c760ae74099a7217d8
```

Permisos observados: `root:root`, modo `0640`.

El Compose define:

- MariaDB `11.8.9` fijada por digest.
- Persistencia de base de datos en `/srv/encit/data/revista/test/mariadb`.
- Montaje individual de `config.inc.php` como solo lectura.
- Directorios persistentes para archivos privados, archivos públicos y caché.
- Redes externas `ojs_internal` y `encit_control_edge`.
- Alias de proxy `revista-test-web`.
- No declara publicación directa de puertos.

### 4.2 Directorios y configuración instalada

Se verificaron estos identificadores y modos:

| Ruta | UID:GID | Modo |
|---|---:|---:|
| Raíz de TEST | `0:0` | `0750` |
| MariaDB | `999:999` | `0750` |
| Configuración | `33:33` | `0750` |
| `config.inc.php` | `33:33` | `0640` |
| Archivos privados | `33:33` | `0750` |
| Archivos públicos | `33:33` | `0750` |
| Caché | `33:33` | `0750` |

El archivo de configuración reportó `installed=On`. La combinación de propietario `www-data`, modo `0640` y montaje Compose de solo lectura es coherente con la operación posterior a la instalación.

El generador no debe volver a ejecutarse sobre esta instalación: se niega a sobrescribir un `config.inc.php` existente y su plantilla de salida establece `installed=Off`.

## 5. Contrato del generador y ejemplos de entorno

La inspección del generador confirmó que:

- Se ejecuta como root y requiere Docker y Python 3.
- Lee un archivo de entorno mediante un parser limitado; no evalúa el contenido como shell.
- Verifica la imagen local sin descargarla.
- Extrae el template oficial de la imagen OJS.
- Genera secretos sin imprimirlos.
- Publica el archivo de forma exclusiva, sin sobrescribir un destino existente.
- Exige `OJS_SANDBOX=Off`, URL HTTPS y directorios persistentes absolutos ya existentes.
- Desactiva los ejecutores integrados de trabajos y tareas.
- Distingue TEST mediante `IMAGE` y PROD mediante `OJS_IMAGE`.

Se detectó una incompatibilidad en el ejemplo PROD observado: declaraba `IMAGE`, `SMTP_USER` y `SMTP_PASSWORD`, mientras que el generador para PROD requiere `OJS_IMAGE`, `SMTP_SECURITY=tls`, `SMTP_USERNAME`, `SMTP_PASSWORD` y `SMTP_FROM_ADDRESS`. El ejemplo PROD también contenía marcadores de posición para rutas y SMTP. Por ello no debía considerarse validado ni listo para uso.

En el ejemplo TEST, `IMAGE`, `SMTP_HOST` y `SMTP_PORT` coinciden con el contrato mínimo del generador; las variables `SMTP_USER` y `SMTP_PASSWORD` no son consumidas por la rama TEST del generador inspeccionado y requieren una decisión explícita de contrato.

## 6. Criterios para cerrar el material

Antes de considerar versionado el conjunto `deploy/`, deben cumplirse estas condiciones:

1. README describe el flujo de preparación, instalación inicial y operación posterior, sin confundirlos.
2. Compose TEST conserva las rutas, redes y montajes comprobados; no se debe alterar el servicio instalado por el solo hecho de documentarlo.
3. El generador se documenta como herramienta de inicialización exclusiva, nunca como mecanismo de regeneración de una instalación existente.
4. Los ejemplos TEST y PROD utilizan nombres de variables compatibles con Compose y generador, con valores ficticios seguros.
5. Los archivos reales `.env`, secretos, configuraciones generadas, respaldos y datos persistentes quedan excluidos.
6. La validación sintáctica y las comprobaciones estáticas no inician ni recrean servicios.
7. Se revisa el diff completo y el estado Git antes de crear el commit y publicarlo en Gitea.

## 7. Límites de esta evidencia

Esta revisión se basa en salidas de comandos proporcionadas por el administrador el 3 de diciembre de 2026. No representa una inspección directa del host ni una comprobación en vivo de Gitea.

En el momento de esta revisión, el material `deploy/` seguía sin seguimiento en el clon local. No se afirma que ya haya sido corregido, committeado o publicado. Tampoco se afirma que TEST o PROD hayan sido desplegados como consecuencia de esta revisión.

La documentación de GitHub registra el estado y los criterios de cierre; no sincroniza ni modifica el repositorio Gitea ni los servidores.
