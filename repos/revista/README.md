> **Responsabilidad del repositorio:** este directorio del espejo GitHub documenta Revista Xitle. El Compose que consume el pipeline está en Gitea encit/encit-infrastructure, ruta repos/revista/deploy/<entorno>/docker-compose.yml relativa a la raíz del repositorio maestro. La implementación de la imagen OJS está en Gitea encit/revista. El PR GitHub no sincroniza ni despliega cambios a Gitea.
>
> **Regla de revisión:** antes de afirmar qué configuración está activa, identificar el remoto, rama y commit del checkout Jenkins que ejecutó el pipeline. No usar un Compose del PR como evidencia del contenido aplicado en Gitea/host.

# Revista Xitle (OJS)

Stack independiente para OJS 3.5.0-6 (imagen construida y validada en TEST; la referencia del Registry debe coincidir con el manifiesto operativo de Gitea). El identificador interno `revista` se conserva en
nombres de repositorio, servicios y rutas de almacenamiento; los hostnames públicos e internos
del servicio utilizan el nombre Xitle.

- DEV: `xitle.dev.encit.unam.mx`
- TEST: `xitle.test.encit.unam.mx`
- PROD: `xitle.encit.unam.mx`

La imagen incluye el código OJS; los datos se separan en:

- MariaDB
- `config.inc.php`
- `files_dir` privado
- `public/`
- `cache/`

DEV/TEST usan `sandbox=On` y Mailpit compartido. Producción usa SMTP institucional.

## Persistencia de producción

- MariaDB: `/srv/encit/data/revista/prod/mariadb` (SSD RAID1).
- Configuración: `/srv/encit/data/revista/prod/config` (SSD RAID1).
- Caché: `/srv/encit/data/revista/prod/cache` (SSD RAID1).
- Archivos privados: `/data/encit/data/revista/prod/files` (HDD RAID5).
- Archivos públicos: `/data/encit/data/revista/prod/public` (HDD RAID5).
- Respaldos: `/data/encit/backups/revista/prod` (HDD RAID5).

El bootstrap prepara los directorios y asigna los directorios de escritura de OJS a
`www-data` (33:33), identidad utilizada por la imagen basada en `php:8.3-apache-bookworm`.
La imagen MariaDB verificada en TEST es mariadb:11.8.9, digest
sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc,
con usuario mysql UID/GID 999:999. La referencia de producción debe mantenerse
fijada por digest; no usar la etiqueta flotante mariadb:11.8.
