# Cierre y versionado del material de despliegue de Revista Xitle

**Fecha de revisión:** 3 de diciembre de 2026  
**Repositorio de aplicación:** Gitea `encit/revista`  
**Rama de trabajo:** `deploy/ojs-material-2026-12-03`  
**Base remota observada:** `origin/main` en `21ae67c0dbfaf318b012d88f3df514cc1769188c`  
**Commit local de material:** `ae3f15ba62678c66c7b9839f07ffe15c1cc39c53`  
**Repositorio documental:** GitHub `Lukisimas/encit`  
**PR documental:** [#3](https://github.com/Lukisimas/encit/pull/3)

## 1. Objetivo y alcance

Registrar la revisión, actualización y commit local del material `deploy/` para OJS 3.5.0-6, manteniendo separados TEST y PROD, excluyendo secretos y respaldos, y describiendo el flujo de preparación inicial, instalación y operación posterior.

Esta documentación no autoriza ni ejecuta despliegues, reinicios, migraciones, cambios de DNS, firewall ni modificaciones de producción. Las validaciones estáticas no iniciaron servicios. El push confirmado publica la rama de trabajo en Gitea, pero no equivale a integrar los cambios en `main` ni a desplegar.

## 2. Estado Git de Gitea

Se confirmó que el repositorio local de aplicación es `encit/revista`, distinto del repositorio de infraestructura `encit/encit-infrastructure`.

La rama local de trabajo se creó desde `origin/main`:

- Rama: `deploy/ojs-material-2026-12-03`.
- Base: `origin/main`.
- HEAD base: `21ae67c0dbfaf318b012d88f3df514cc1769188c`.
- Commit local: `ae3f15ba62678c66c7b9839f07ffe15c1cc39c53`.
- Mensaje: `Add OJS deployment material`.
- El commit agrega exactamente cinco archivos, con 504 inserciones.
- La rama quedó sincronizada con `origin/deploy/ojs-material-2026-12-03` después del push.
- El estado local reportado no muestra diferencias entre la rama y su upstream; los seis respaldos `.bak-*` permanecen sin seguimiento y fuera del commit.

El commit contiene:

- `deploy/README.md`
- `deploy/production/.env.example`
- `deploy/scripts/generate-config.sh`
- `deploy/testing/.env.example`
- `deploy/testing/compose.yaml`

El push a Gitea se confirmó el 3 de diciembre de 2026. La salida de `git ls-remote --heads origin deploy/ojs-material-2026-12-03` devolvió el SHA `ae3f15ba62678c66c7b9839f07ffe15c1cc39c53` para `refs/heads/deploy/ojs-material-2026-12-03`, coincidente con el commit publicado.

La imagen endurecida OJS ya estaba integrada en `origin/main`; no se volvió a publicar el Dockerfile como parte de esta tarea.

## 3. Exclusiones

Los archivos reales `.env` no forman parte del commit. La comprobación previa con `git check-ignore -v` confirmó que `deploy/testing/.env` y `deploy/production/.env` quedan excluidos por la regla `.gitignore: .env`.

Permanecen fuera del commit y sin seguimiento los siguientes respaldos locales:

- `Dockerfile.bak-https-proxy-20261130-175740`
- `Dockerfile.bak-php-limits-20261130-184809`
- `deploy/scripts/generate-config.sh.bak-20261127`
- `deploy/scripts/generate-config.sh.bak-lines-20261127`
- `deploy/testing/compose.yaml.bak-postinstall-20261130-182409`
- `deploy/testing/compose.yaml.bak-preinstall-20261130-180357`

No se borró ningún respaldo. También deben excluirse credenciales, claves, certificados privados, `config.inc.php`, bases de datos, archivos de usuarios, cachés y demás datos persistentes.

## 4. Cambios incluidos

### 4.1 README

El README documenta:

- Separación de variables y secretos por entorno.
- Preparación del archivo local de TEST.
- Uso del generador como herramienta de inicialización exclusiva.
- Instalación inicial y retorno a montaje de solo lectura.
- Rutas persistentes, redes y alias de TEST.
- Operación posterior a la instalación.
- Contrato esperado para el ejemplo PROD.
- Límites de las validaciones y exclusiones de versionado.

Advierte que el generador no debe ejecutarse sobre una instalación existente y que el procedimiento no autoriza iniciar o reiniciar servicios.

### 4.2 Ejemplos de entorno

El ejemplo TEST conserva `IMAGE`, variables MariaDB, rutas persistentes, `OJS_SANDBOX=Off` y SMTP hacia Mailpit. Incluye:

```ini
OJS_CONFIG_READ_ONLY=true
```

El valor predeterminado mantiene el montaje de `config.inc.php` como solo lectura. La opción `false` se reserva al procedimiento de instalación inicial y requiere autorización operativa específica. El `.env` real no se modificó.

El ejemplo PROD usa:

- `OJS_IMAGE` en lugar de `IMAGE`.
- `SMTP_SECURITY=tls`.
- `SMTP_USERNAME`, `SMTP_PASSWORD` y `SMTP_FROM_ADDRESS`.
- Rutas persistentes PROD separadas de TEST.
- Imagen OJS 3.5.0-6 fijada por digest.

Los valores sensibles son marcadores; no se incorporaron credenciales reales. El Compose operativo de producción y su contrato pertenecen a `encit/encit-infrastructure`.

### 4.3 Compose TEST

Se conservan MariaDB 11.8.9 fijada por digest, rutas persistentes, redes externas `ojs_internal` y `encit_control_edge`, alias `revista-test-web` y ausencia de publicación directa de puertos.

El montaje de configuración quedó parametrizado con valor predeterminado seguro:

```yaml
read_only: ${OJS_CONFIG_READ_ONLY:-true}
```

No se ejecutó `docker compose up`, `down`, `restart` ni recreación de contenedores.

### 4.4 Generador

El generador distingue TEST mediante `IMAGE` y PROD mediante `OJS_IMAGE`. Para PROD exige `SMTP_SECURITY=tls`, `SMTP_USERNAME`, `SMTP_PASSWORD` y `SMTP_FROM_ADDRESS`.

Requiere root, Docker y Python 3; inspecciona una imagen local, genera secretos sin imprimirlos y no sobrescribe un `config.inc.php` existente. La revisión del diff detectó una oportunidad de robustecer la limpieza del temporal del template: se corrigió para que el archivo temporal se elimine también si falla la copia desde el contenedor o la lectura del template. La limpieza del contenedor temporal se conserva.

## 5. Evidencia de TEST instalada

El administrador reportó que la instalación de OJS terminó correctamente el 3 de diciembre de 2026. Las verificaciones compartidas indicaron:

| Elemento | Propietario UID:GID | Modo |
|---|---:|---:|
| Raíz de TEST | `0:0` | `0750` |
| MariaDB | `999:999` | `0750` |
| Directorio de configuración | `33:33` | `0750` |
| `config.inc.php` | `33:33` | `0640` |
| Archivos privados | `33:33` | `0750` |
| Archivos públicos | `33:33` | `0750` |
| Caché | `33:33` | `0750` |

La configuración reportó `installed=On`. No regenerar el archivo ni cambiar el montaje del contenedor existente como parte de esta revisión.

## 6. Validaciones y huellas

Validaciones reportadas durante la preparación y el commit:

- `bash -n deploy/scripts/generate-config.sh`: OK, incluida la versión con limpieza de temporal corregida.
- `docker compose --env-file deploy/testing/.env -f deploy/testing/compose.yaml config --quiet`: OK.
- `git check-ignore -v` para los archivos reales de entorno: confirmó exclusión.
- `git diff --cached --check` y `git diff --check`: sin errores antes del commit.
- Se verificó que el staging contuviera exactamente los cinco archivos previstos.
- Se revisó el diff completo antes de autorizar el commit.
- La inspección posterior confirmó que el commit contiene exactamente los cinco archivos previstos y que los respaldos permanecen sin seguimiento.

Las huellas SHA-256 registradas antes de la última corrección del generador fueron:

| Archivo | SHA-256 |
|---|---|
| `deploy/README.md` | `a81d622d352170046328c04b820ad46272087313c2e28971cd28d97e81902dc2` |
| `deploy/testing/.env.example` | `910f5257646824d29e0d3ee7363b87151972be8e3726d70626813bef2ee83a0d` |
| `deploy/production/.env.example` | `42fc1646c06945547db6cedf7275857d0ee475c72029f46e6fe4319fdcadc93b` |
| `deploy/testing/compose.yaml` | `84166f1ff5b906af9eee50f4e7950a93ac5f5b268c62e6152a20b0a39abd0b6a` |

La huella del generador no se consigna porque el archivo recibió después la corrección de limpieza del temporal y no se volvió a calcular su SHA-256. No se iniciaron ni reiniciaron servicios durante estas validaciones.

## 7. Estado de publicación y siguientes pasos

El material está publicado en la rama remota `deploy/ojs-material-2026-12-03` de Gitea. La verificación con `git ls-remote --heads` confirmó que la referencia remota apunta al siguiente commit:

```text
ae3f15ba62678c66c7b9839f07ffe15c1cc39c53
Add OJS deployment material
```

El push a Gitea quedó confirmado: la rama local aparece sincronizada con `origin/deploy/ojs-material-2026-12-03` y `git ls-remote` devolvió el mismo SHA del commit publicado. Los seis respaldos `.bak-*` continúan sin seguimiento; no se incluyeron en el commit ni se eliminaron.

El PR documental #3 de GitHub permanece abierto, en estado de borrador, y no se ha fusionado. Esta actualización registra la publicación de la rama de trabajo de Gitea; no representa integración en `main`, despliegue de la aplicación ni cambios en producción.

Este documento registra resultados reportados por el administrador y la revisión del repositorio local. No representa inspección directa de los servidores ni despliegue de cambios.
