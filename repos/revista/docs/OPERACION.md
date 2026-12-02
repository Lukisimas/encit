# Operación OJS

## Identidad y permisos

La imagen de aplicación se construye desde `php:8.3-apache-bookworm`; Apache/PHP ejecuta como
`www-data` (UID/GID 33:33). El bootstrap de producción valida esa identidad y prepara los
directorios de escritura de OJS con propietario 33:33 y modo 0750.

Generar `config.inc.php` como root para que el archivo quede con propietario 33:33 y modo 0640:

```bash
sudo ./scripts/generate-config.sh
```

No aplicar `chmod 777` ni asignar permisos recursivos sin evaluar el impacto. El directorio de
MariaDB se deja preparado, pero su propietario no se fija desde el bootstrap: antes del primer
arranque, descargar la imagen aprobada y consultar el UID/GID real de `mysql`:

```bash
docker run --rm mariadb:11.8 id mysql
```

La imagen oficial inicializa el volumen y administra su propiedad durante el primer arranque.
Verificar los logs y el estado healthy de MariaDB antes de iniciar OJS.

## Operación

- Plugins y temas deben versionarse / incorporarse a la imagen, no editarse dentro del contenedor.
- Antes de upgrades: backup DB + files + public + config.
- Ensayar `tools/upgrade.php` en TEST con una copia sanitizada o controlada.
- DEV/TEST: `sandbox=On`, Mailpit.
- PROD: `sandbox=Off`, SMTP institucional.
- Revisar logs del `worker` y `scheduler`.
- `worker` y `scheduler` ejecutan como UID/GID 33:33 (`www-data`) y sólo se conectan a
  `ojs_internal`; el servicio `web` es el único que se conecta a `encit_prod_edge`.

## Preparación de persistencia en producción (1-dic-2026)

Tras autorización expresa del administrador, se crearon en el host `produccion` los siete
directorios de persistencia de OJS. La comprobación se realizó con `stat` y confirmó los
propietarios, grupos y modos siguientes:

| Ruta | UID:GID | Propietario/grupo mostrado por el host | Modo |
|---|---:|---|---:|
| `/srv/encit/data/revista/prod` | `0:33` | `root:www-data` | `0750` |
| `/srv/encit/data/revista/prod/mariadb` | `999:999` | `UNKNOWN:systemd-journal` | `0750` |
| `/srv/encit/data/revista/prod/config` | `33:33` | `www-data:www-data` | `0750` |
| `/srv/encit/data/revista/prod/cache` | `33:33` | `www-data:www-data` | `0750` |
| `/data/encit/data/revista/prod` | `0:33` | `root:www-data` | `0750` |
| `/data/encit/data/revista/prod/files` | `33:33` | `www-data:www-data` | `0750` |
| `/data/encit/data/revista/prod/public` | `33:33` | `www-data:www-data` | `0750` |

La distribución respeta el almacenamiento del servidor: MariaDB, configuración y caché en el
SSD montado en `/`; archivos privados y públicos en el HDD montado en `/data`. En la
inspección se verificaron ambos montajes (`/dev/sda2` y `/dev/sdb1`) y el espacio disponible
reportado fue de 392 GB en SSD y 62 TB en HDD.

El directorio de respaldos `/data/encit/backups/revista/prod` no se modificó; se observó
`deploy:deploy`, modo `0700`. No se crearon archivos de configuración ni secretos, no se
descargaron imágenes y no se iniciaron contenedores OJS/MariaDB.

**Nota sobre MariaDB:** el directorio se creó con UID/GID numéricos `999:999`, según la
autorización operativa. El host resolvió el nombre del UID como `UNKNOWN` y el GID como
`systemd-journal`; esto no cambia los identificadores numéricos almacenados en el sistema de
archivos. Antes del primer arranque debe verificarse que la imagen MariaDB exacta y fijada para
PROD utilice efectivamente esa identidad, tal como establece el procedimiento anterior. No
declarar validada la compatibilidad de propiedad con la imagen hasta realizar esa comprobación.

**Estado:** directorios creados y modos/UID/GID comprobados. La preparación no equivale al
despliegue de OJS: no hay imágenes OJS/MariaDB descargadas ni servicios iniciados en PROD.
