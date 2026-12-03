# Almacenamiento del servidor de producción

## Hardware y RAID identificados

Inventario observado en el servidor de producción:

| Componente | Configuración | Capacidad / estado |
|---|---|---|
| Controladora SSD | HPE MR416i-p Gen11 | RAID1, Optimal |
| Discos SSD | 2 × SATA SSD de 480 GB | Logical Drive de 446.625 GiB |
| Sistema | `/dev/sda` | ext4 en `/`, EFI y swap |
| Controladora HDD | HPE MR408i-o Gen11 | RAID5, Optimal |
| Discos HDD | 4 × SATA HDD de 24 TB | Logical Drive de 65.482 TiB |
| Volumen de datos | `/dev/sdb1` | ext4, montado en `/data` |

El RAID1 de SSD tolera la falla de uno de sus dos discos. El RAID5 de cuatro discos tolera la falla de un disco; durante la degradación y reconstrucción existe mayor exposición a una segunda falla. La capacidad utilizable no equivale a la suma nominal de los discos.

## Distribución de cargas

### SSD RAID1

Se reserva para el sistema operativo y operaciones sensibles a latencia:

- Debian y Docker Engine (incluido `/var/lib/docker`).
- Bases de datos MariaDB de OJS y Moodle.
- Configuración de aplicaciones, archivos de despliegue y cachés.
- Configuración y estado operativo de Certbot/Let's Encrypt.
- Configuración del proxy inverso.

### HDD RAID5 montado en /data

Se reserva para datos voluminosos y copias locales:

- OJS: archivos privados y directorio público.
- Moodle: `moodledata`.
- Respaldos locales por aplicación.
- Archivos históricos y exportaciones.

## Rutas propuestas

```text
/srv/encit/
  platform/production/
    letsencrypt/              # estado y certificados Certbot (SSD)
  apps/<app>/prod/             # despliegues
  data/<app>/prod/             # MariaDB, configuración y caché

/data/encit/
  data/revista/prod/files/
  data/revista/prod/public/
  data/moodle/prod/moodledata/
  backups/<app>/prod/
  archives/
```

Las rutas de OJS y Moodle se declaran en sus respectivos `.env.example`. Los respaldos locales se escriben en `/data/encit/backups/<app>/prod`. El almacenamiento local no sustituye una copia externa/offsite.

## Montaje y protección

El volumen de datos se identifica por UUID `5d642b08-fac8-48fa-8f9b-5976c66af37c` y se monta en `/data` mediante `/etc/fstab`. El bootstrap de producción compara ese UUID antes de crear directorios; así evita escribir accidentalmente en el directorio `/data` del filesystem raíz cuando el RAID no esté montado.

No formatear, reparticionar ni modificar RAID como parte del bootstrap. La comprobación de UUID no reemplaza la supervisión de salud de las controladoras y discos.

## Permisos

Los directorios se crean inicialmente con permisos restrictivos. Antes de desplegar servicios deben definirse los UID/GID efectivos de cada imagen y asignarse propietarios/permisos mínimos necesarios. No aplicar `chmod 777` como solución.

## Respaldos y recuperación

RAID protege disponibilidad ante ciertas fallas físicas; no protege contra borrado, corrupción lógica, ransomware, errores administrativos ni pérdida del servidor. Mantener una copia externa, verificar checksums y probar restauraciones en TEST. Consultar [Respaldos](06_RESPALDOS.md).


## Confirmación del layout de bloques

**Fecha de recepción:** 26 de noviembre de 2026  
**Equipo:** servidor de producción  
**Comando ejecutado:** `lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL`.

El administrador compartió el siguiente inventario:

```text
NAME     SIZE TYPE FSTYPE MOUNTPOINTS MODEL
sda    446.6G disk                    MR416i-p Gen11
├─sda1   976M part vfat   /boot/efi
├─sda2 422.6G part ext4   /
└─sda3    23G part swap   [SWAP]
sdb     65.5T disk                    MR408i-o Gen11
└─sdb1  65.5T part ext4   /data
```

**Evaluación:** la salida confirma el layout esperado y coincide con el inventario y la distribución de almacenamiento descritos anteriormente: el logical drive SSD de la controladora MR416i-p contiene EFI, raíz ext4 y swap; el logical drive HDD de la MR408i-o contiene una partición ext4 montada en `/data`. No se solicitó ni realizó una nueva prueba de RAID, filesystem, UUID o montaje; esas validaciones ya están descritas en este documento.

**Estado:** layout de bloques confirmado nuevamente. Se conserva la separación prevista: sistema, Docker y datos de baja latencia en SSD; archivos voluminosos y respaldos locales en `/data`. No se modificó particionado, filesystem, RAID ni `/etc/fstab`.

## Confirmación de filesystems montados (1-dic-2026)

En una inspección de sólo lectura del servidor de producción, el administrador compartió df -hT, findmnt y lsblk. Se confirmó:

| Punto de montaje | Dispositivo | Filesystem | Tamaño reportado | Disponible |
|---|---|---|---:|---:|
| / | /dev/sda2 | ext4 | 415G | 392G |
| /data | /dev/sdb1 | ext4 | 66T | 62T |

findmnt confirmó ambos montajes activos: / desde /dev/sda2 y /data desde /dev/sdb1. lsblk identificó /dev/sda como logical drive de la controladora HPE MR416i-p Gen11 y /dev/sdb como logical drive de la HPE MR408i-o Gen11; /dev/sda1 contiene EFI y /dev/sda3 swap.

**Evaluación:** la separación de almacenamiento prevista está presente: sistema, Docker, base de datos y configuración en SSD; archivos OJS y respaldos en /data. Esta inspección no valida SMART/estado de RAID, UUID, restauración de respaldos ni rendimiento. No se modificaron montajes, particiones ni permisos.