# Cierre y versionado del material de despliegue de Revista Xitle

**Fecha de revisión:** 3 de diciembre de 2026  
**Repositorio de aplicación:** Gitea `encit/revista`  
**Rama de trabajo local:** `deploy/ojs-material-2026-12-03`  
**Base remota observada:** `origin/main` en `21ae67c0dbfaf318b012d88f3df514cc1769188c`  
**Repositorio documental:** GitHub `Lukisimas/encit`  
**PR documental:** [#3](https://github.com/Lukisimas/encit/pull/3)

## 1. Objetivo y alcance

Registrar la revisión y actualización del material `deploy/` para OJS 3.5.0-6, manteniendo separados TEST y PROD, excluyendo secretos y respaldos, y describiendo el flujo de preparación inicial, instalación y operación posterior.

Esta documentación no autoriza ni ejecuta despliegues, reinicios, migraciones, cambios de DNS, firewall ni modificaciones de producción. Las validaciones descritas fueron estáticas y no iniciaron servicios.

## 2. Estado Git de Gitea

Se confirmó que el repositorio local de aplicación es `encit/revista`, distinto del repositorio de infraestructura `encit/encit-infrastructure`.

La rama local de trabajo se creó correctamente desde `origin/main`:

- Rama: `deploy/ojs-material-2026-12-03`.
- Base: `origin/main`.
- HEAD base observado: `21ae67c0dbfaf318b012d88f3df514cc1769188c`.
- El árbol de trabajo mostró los respaldos `Dockerfile.bak-*` y `deploy/` sin seguimiento.
- No se realizó commit ni push a Gitea durante esta revisión.

La imagen endurecida OJS ya estaba integrada en `origin/main`; no se debe volver a publicar la implementación del Dockerfile como parte de esta tarea documental.

## 3. Archivos de despliegue revisados

El conjunto de material previsto para versionado contiene exactamente:

- `deploy/README.md`
- `deploy/testing/compose.yaml`
- `deploy/testing/.env.example`
- `deploy/production/.env.example`
- `deploy/scripts/generate-config.sh`

Los archivos reales `.env` no forman parte del conjunto. `git check-ignore -v` confirmó que `deploy/testing/.env` y `deploy/production/.env` quedan excluidos por la regla `.gitignore: .env`.

Se identificaron respaldos locales que deben permanecer excluidos:

- `Dockerfile.bak-https-proxy-20261130-175740`
- `Dockerfile.bak-php-limits-20261130-184809`
- `deploy/scripts/generate-config.sh.bak-20261127`
- `deploy/scripts/generate-config.sh.bak-lines-20261127`
- `deploy/testing/compose.yaml.bak-postinstall-20261130-182409`
- `deploy/testing/compose.yaml.bak-preinstall-20261130-180357`

También deben excluirse credenciales, claves, certificados privados, `config.inc.php`, bases de datos, archivos de usuarios, cachés y demás datos persistentes. No se borró ningún respaldo.

## 4. Cambios revisados en el material

### 4.1 README

El README describe:

- Separación de variables y secretos por entorno.
- Preparación del archivo local de TEST.
- Uso del generador como herramienta de inicialización exclusiva.
- Instalación inicial y retorno a montaje de solo lectura.
- Rutas persistentes, redes y alias de TEST.
- Operación posterior a la instalación.
- Contrato esperado para el ejemplo PROD.
- Límites de las validaciones y exclusiones de versionado.

El documento advierte expresamente que el generador no debe ejecutarse sobre una instalación existente.

### 4.2 Ejemplo TEST

El ejemplo conserva `IMAGE`, las variables MariaDB, las rutas persistentes TEST, `OJS_SANDBOX=Off` y SMTP hacia Mailpit. Añade:

```ini
OJS_CONFIG_READ_ONLY=true
```

El valor predeterminado mantiene el montaje de `config.inc.php` como solo lectura. La opción `false` queda reservada al procedimiento de instalación inicial y requiere autorización operativa específica. No se modificó el `.env` real.

### 4.3 Ejemplo PROD

Se corrigió el contrato de variables:

- `OJS_IMAGE` en lugar de `IMAGE`.
- `SMTP_SECURITY=tls`.
- `SMTP_USERNAME`, `SMTP_PASSWORD` y `SMTP_FROM_ADDRESS`.
- Rutas persistentes de PROD separadas de TEST.
- Imagen OJS 3.5.0-6 fijada por digest.

El ejemplo contiene marcadores para credenciales y servidor SMTP; no contiene credenciales reales. El Compose operativo de producción y su contrato pertenecen a `encit/encit-infrastructure`, no a este Compose de TEST.

### 4.4 Compose TEST

Se conservan MariaDB 11.8.9 fijada por digest, las rutas persistentes, las redes externas `ojs_internal` y `encit_control_edge`, el alias `revista-test-web` y la ausencia de publicación directa de puertos.

El único cambio funcional en el archivo fue parametrizar el montaje de configuración, con valor predeterminado seguro:

```yaml
read_only: ${OJS_CONFIG_READ_ONLY:-true}
```

No se ejecutó `docker compose up`, `down`, `restart` ni recreación de contenedores.

### 4.5 Generador

El generador se mantuvo sin modificaciones. Su SHA-256 observado permaneció:

```text
8dab08ef9ad01736c1c50f672773fbd2ad26cf80a68b0ef1c1d5ae26db938275
```

La inspección de su contrato confirmó que distingue TEST mediante `IMAGE` y PROD mediante `OJS_IMAGE`; para PROD exige `SMTP_SECURITY=tls`, `SMTP_USERNAME`, `SMTP_PASSWORD` y `SMTP_FROM_ADDRESS`. Requiere root, Docker y Python 3, inspecciona una imagen local, genera secretos sin imprimirlos y no sobrescribe un `config.inc.php` existente.

## 5. Evidencia de TEST instalada

El administrador reportó la instalación de OJS completada con éxito el 3 de diciembre de 2026. Las verificaciones compartidas indicaron:

| Elemento | Propietario UID:GID | Modo |
|---|---:|---:|
| Raíz de TEST | `0:0` | `0750` |
| MariaDB | `999:999` | `0750` |
| Directorio de configuración | `33:33` | `0750` |
| `config.inc.php` | `33:33` | `0640` |
| Archivos privados | `33:33` | `0750` |
| Archivos públicos | `33:33` | `0750` |
| Caché | `33:33` | `0750` |

La configuración reportó `installed=On`. No regenerar el archivo ni cambiar el montaje del contenedor existente como parte de la revisión documental.

## 6. Huellas y validaciones

Huellas SHA-256 de los archivos revisados después de la actualización:

| Archivo | SHA-256 |
|---|---|
| `deploy/README.md` | `a81d622d352170046328c04b820ad46272087313c2e28971cd28d97e81902dc2` |
| `deploy/testing/.env.example` | `910f5257646824d29e0d3ee7363b87151972be8e3726d70626813bef2ee83a0d` |
| `deploy/production/.env.example` | `42fc1646c06945547db6cedf7275857d0ee475c72029f46e6fe4319fdcadc93b` |
| `deploy/testing/compose.yaml` | `84166f1ff5b906af9eee50f4e7950a93ac5f5b268c62e6152a20b0a39abd0b6a` |
| `deploy/scripts/generate-config.sh` | `8dab08ef9ad01736c1c50f672773fbd2ad26cf80a68b0ef1c1d5ae26db938275` |

Validaciones reportadas:

- `bash -n deploy/scripts/generate-config.sh`: OK.
- `docker compose --env-file deploy/testing/.env -f deploy/testing/compose.yaml config --quiet`: OK.
- `git check-ignore -v` para los archivos reales de entorno: confirmó exclusión.
- El Compose se leyó con privilegios administrativos porque tiene propietario `root:root`, modo `0640`.
- No se iniciaron ni reiniciaron servicios durante estas validaciones.

## 7. Estado de publicación y siguientes pasos

La actualización local del material fue revisada, pero al registrar esta evidencia aún no se había confirmado un commit ni push a Gitea. Por tanto, no se afirma que los cinco archivos estén publicados en el remoto.

El siguiente paso en Gitea es revisar el diff completo, preparar staging solo con los cinco archivos enumerados y verificar que no entren respaldos ni archivos reales `.env`. El commit y push a Gitea requieren autorización expresa separada.

Este documento registra los resultados reportados por el administrador y la revisión documental en GitHub. No representa inspección directa de los servidores ni despliegue de cambios.
