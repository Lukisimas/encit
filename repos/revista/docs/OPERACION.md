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
- `worker` y `scheduler` ejecutan como UID/GID 33:33 (`www-data`). La topología de red
  debe verificarse en el Compose del repositorio Gitea `encit/encit-infrastructure`
  y en el commit consumido por Jenkins; no inferirla desde el espejo GitHub.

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

**Nota sobre MariaDB:** la imagen exacta `mariadb:11.8.9` se inspeccionó en TEST el
1-dic-2026 y confirmó `mysql` con UID/GID `999:999`, compatible con la propiedad numérica
del directorio de datos preparado en PROD. Esta comprobación no sustituye la fijación de una
versión/digest exactos en el Compose de producción; no debe dejarse `mariadb:11.8` flotante.

**Estado:** directorios creados y modos/UID/GID comprobados. La preparación no equivale al
despliegue de OJS: no hay imágenes OJS/MariaDB descargadas ni servicios iniciados en PROD.

## Publicación de imagen OJS en Gitea Registry (1-dic-2026)

Se publicó desde TEST la imagen ya validada, sin reconstruirla, con la referencia acordada:

```text
git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6
```

El `docker push` terminó correctamente. El Registry reportó el digest
`sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`,
que coincide con el ID de imagen que ejecutaba el contenedor TEST
`encit-revista-test-web-1`. La inspección local confirmó la referencia publicada en
`RepoDigests` y conservó la etiqueta local `encit/revista:ojs-3.5.0-6-test`.

La publicación acredita que el artefacto fue aceptado por el Registry; todavía no se ha
verificado una descarga autenticada desde PROD. No se descargó la imagen en PROD ni se
iniciaron servicios allí. La autenticación de Docker se realizó con un directorio temporal
bajo `/run`, eliminado al terminar el bloque de comandos.

## Verificación de acceso al Registry desde producción (1-dic-2026)

Tras autorizarse la descarga de verificación en `produccion`, el primer intento de
autenticación/descarga no llegó al Registry. Docker informó un fallo de resolución DNS:

```text
Get "https://git.infra.encit.unam.mx/v2/":
dial tcp: lookup git.infra.encit.unam.mx on 132.248.10.2:53: no such host
```

El error ocurrió antes de autenticar al usuario y antes de descargar capas. Por tanto, no
demuestra un problema de credenciales ni la inexistencia del paquete. La imagen no se
descargó y no se inició ni recreó ningún contenedor OJS.

El diagnóstico posterior en PROD confirmó:

- `/etc/resolv.conf` contiene los resolvers institucionales `132.248.10.2` y
  `132.248.204.1`; `getent ahostsv4` no resolvió el FQDN con la configuración actual.
- La consulta directa a `10.129.100.1` resolvió `git.infra.encit.unam.mx` a
  `10.129.100.2`, tanto por UDP como por TCP.
- La ruta hacia `10.129.100.1` usa `10.129.101.1`, interfaz `ens15f0`, origen
  `10.129.101.2`.
- La conexión TCP a `10.129.100.2:443` está abierta.
- La prueba HTTPS con `curl --cacert` no llegó a validar el certificado: curl devolvió
  error 77 porque no pudo abrir
  `/usr/local/share/ca-certificates/encit-internal-root-ca.crt`. Esto no demuestra un
  defecto del certificado presentado por Gitea; falta comprobar la ubicación/instalación
  de la CA interna en PROD.

No se han cambiado DNS, rutas, reglas de firewall ni almacenes de certificados. Tampoco se
descargó la imagen en PROD ni se iniciaron servicios. **Pendiente:** localizar/verificar la
CA interna en PROD, validar TLS y después repetir la descarga autenticada comprobando que
el ID de imagen sea exactamente
`sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`.

### Resultado de búsqueda de la CA interna en PROD (1-dic-2026)

La búsqueda de solo lectura en `/usr/local/share/ca-certificates` y `/etc/ssl/certs`
no encontró archivos cuyo nombre contenga `encit` ni certificados cuyo contenido
contenga el sujeto `ENCiT Internal Root CA`. Además, `stat` confirmó que no existe
`/usr/local/share/ca-certificates/encit-internal-root-ca.crt`.

Por ello, el error 77 de curl se explica por la ausencia del archivo de CA indicado en
PROD; aún no se ha probado la validación TLS contra una copia válida de la CA. No se
instaló ni copió ningún certificado y no se modificó el almacén de confianza del sistema.
**Pendiente:** obtener la CA interna desde su fuente administrada y verificar su huella/
identidad antes de instalarla; después ejecutar `update-ca-certificates` y validar HTTPS
con la cadena de confianza. La descarga autenticada de la imagen continúa pendiente.

### Verificación de la CA interna en TEST (1-dic-2026)

Se inspeccionó en `pruebas` el certificado
`/usr/local/share/ca-certificates/encit-internal-root-ca.crt`. OpenSSL confirmó:

- Subject e issuer autofirmados: `C=MX, O=UNAM, OU=ENCiT, CN=ENCiT Internal Root CA`.
- Número de serie: `7F4920035DD0F9A2B014035019770F3DEF61F70A`.
- Vigencia: 21-ago-2026 22:30:40 GMT a 18-ago-2036 22:30:40 GMT.
- Huella SHA-256: `C6:62:ED:C2:95:2C:23:50:DC:FC:78:3E:30:76:6E:B4:69:18:6A:B6:57:A6:40:36:84:6C:54:36:66:23:F3:B7`.
- `openssl x509 -checkend 0`: certificado vigente.
- Propiedad y permisos: `root:root`, modo `0644`, tamaño 1960 bytes.

Esta huella será la referencia para verificar byte a byte la CA transferida a PROD. La
inspección no modificó el certificado de TEST ni el almacén de confianza de PROD. La
transferencia e instalación en PROD aún no se han realizado y requieren autorización
específica.


### Transferencia e instalación de la CA interna en PROD (1-dic-2026)

Tras autorización expresa, se transfirió desde TEST a PROD el certificado
`encit-internal-root-ca.crt`, primero a `/tmp`. Antes de instalarlo se verificaron
Subject, Issuer, vigencia y huella SHA-256, coincidentes con el certificado fuente de TEST:

`C6:62:ED:C2:95:2C:23:50:DC:FC:78:3E:30:76:6E:B4:69:18:6A:B6:57:A6:40:36:84:6C:54:36:66:23:F3:B7`.

La instalación en PROD quedó en
`/usr/local/share/ca-certificates/encit-internal-root-ca.crt`, con propietario
`root:root`, modo `0644` y tamaño 1960 bytes. Se ejecutó
`update-ca-certificates` y la comprobación posterior devolvió:

```text
/usr/local/share/ca-certificates/encit-internal-root-ca.crt: OK
HTTP=200 TLS_VERIFY=0
```

La prueba HTTPS se realizó contra `10.129.100.2:443` usando
`curl --resolve git.infra.encit.unam.mx:443:10.129.100.2`; por tanto, valida la cadena
TLS y la respuesta HTTP de Gitea, pero no acredita que la resolución DNS habitual de PROD
esté corregida. La copia temporal en `/tmp` se eliminó.

**Resultado:** la CA interna está instalada y validada en el almacén de confianza de PROD;
Gitea responde por HTTPS con verificación TLS correcta. La configuración DNS de PROD
continúa pendiente de resolver y verificar. No se descargó todavía la imagen OJS del
Registry ni se iniciaron servicios OJS/MariaDB en PROD.

### Diagnóstico de resolución DNS en PROD (2-dic-2026)

Se ejecutaron comprobaciones de solo lectura en `produccion` después de que Docker no
pudiera resolver `git.infra.encit.unam.mx` usando los resolvers institucionales.

Resultados observados:

- `/etc/resolv.conf` fue generado por `dhcpcd` y contiene los resolvers
  `132.248.10.2` y `132.248.204.1`, además del dominio de búsqueda
  `produccion.encit.unam.mx`.
- `getent ahostsv4 git.infra.encit.unam.mx` no devolvió direcciones con la
  configuración DNS actual.
- La consulta directa `dig @10.129.100.1 git.infra.encit.unam.mx A` respondió
  `NOERROR` y devolvió `10.129.100.2`.
- La ruta hacia `10.129.100.1` utiliza el gateway `10.129.101.1`, interfaz
  `ens15f0`, con origen `10.129.101.2`.
- La prueba ICMP a `10.129.100.1` recibió 3 de 3 respuestas, sin pérdida.
- `curl https://git.infra.encit.unam.mx/` falló con error 6
  (`Could not resolve host`) y no estableció conexión HTTPS.

La evidencia confirma que PROD alcanza por IP al DNS de TEST y que una consulta DNS
directa a ese servidor resuelve el nombre interno. El fallo observado está en la
resolución que utiliza actualmente PROD: sus resolvers institucionales no resolvieron
el FQDN en esta prueba. Aún no se ha demostrado que el DNS de TEST acepte consultas
TCP desde PROD ni que HTTPS funcione usando la resolución normal del sistema.

No se modificaron resolvers, rutas, reglas de firewall ni servicios. La descarga de la
imagen OJS no se realizó y no se iniciaron contenedores. **Pendiente:** determinar la
política DNS prevista para PROD y validar el acceso al Registry con dicha configuración,
sin introducir dependencias de producción hacia el DNS/segmento de TEST sin aprobación.

### Aclaración de arquitectura DNS para `*.infra.encit.unam.mx` (2-dic-2026)

El administrador confirma que los nombres bajo `*.infra.encit.unam.mx` son
**internos** y deben resolverse únicamente mediante la infraestructura DNS de ENCiT
configurada en OPNsense, instalado en el servidor `132.247.168.166`. Estos nombres
no deben publicarse ni resultar visibles/resolubles desde redes externas.

Por tanto, la ausencia de resolución de `git.infra.encit.unam.mx` en los resolvers
institucionales de PROD no debe tratarse como un defecto que haya que corregir mediante
DNS público o delegación externa. La consulta directa a `10.129.100.1` que devolvió
`10.129.100.2` demuestra que el DNS de OPNsense/ENCiT respondió desde PROD en esa
prueba; el siguiente diagnóstico debe verificar la interfaz/dirección de OPNsense que
deben utilizar los clientes de PROD y la configuración de overrides/ACL, sin hacer
públicos los registros internos.

No se deben crear registros públicos para `*.infra.encit.unam.mx`, ni cambiar PROD
para usar resolvers externos con el propósito de resolver esos nombres. Cualquier ajuste
de DNS debe conservar la resolución privada y el aislamiento respecto de redes externas.


### Configuración de DNS privado en OPNsense para VLAN 51 (2-dic-2026)

Mediante la interfaz web de OPNsense, el administrador confirmó que Unbound DNS está
habilitado y escucha en el puerto 53 en **todas las interfaces**. La sección Access Lists
no contiene listas configuradas.

En Host Overrides se observaron estos registros A, todos apuntando a
`10.129.100.2` (servidor TEST):

| Nombre completo | Dirección | Descripción |
|---|---|---|
| `xitledev.encit.unam.mx` | `10.129.100.2` | Servidor de pruebas - Desarrollo |
| `xitletest.encit.unam.mx` | `10.129.100.2` | Servidor de pruebas - Testing |
| `jenkinsinfra.encit.unam.mx` | `10.129.100.2` | Servidor Jenkins |
| `gitinfra.encit.unam.mx` | `10.129.100.2` | Servidor git |
| `mailinfra.encit.unam.mx` | `10.129.100.2` | Servidor de correo |

La vista Interfaces Overview confirmó las direcciones de OPNsense:
VLAN 50 (OPT2), `10.129.100.1/28`, red `10.129.100.0/28`; y VLAN 51 (OPT3),
`10.129.101.1/28`, red `10.129.101.0/28`.

En Firewall: Rules, antes del cambio, se observó una regla DNS UDP desde
`VLAN50_NET` hacia `This Firewall`, pero no una regla DNS equivalente para
VLAN 51. Tras autorización expresa, el administrador agregó una regla DNS para VLAN 51.
La configuración exacta de todos sus campos no se capturó en esta sesión; el resultado
funcional se verificó desde PROD.

Las consultas directas desde `produccion` a `10.129.101.1` para
`git.infra.encit.unam.mx A` respondieron correctamente por UDP y TCP, ambas con
`NOERROR`, respuesta autoritativa y dirección `10.129.100.2`. Esto confirma que
OPNsense recibe y responde consultas DNS desde VLAN 51 por ambos transportes.

La consulta de resolución del sistema (`getent ahostsv4 git.infra.encit.unam.mx`)
no mostró salida en esa ejecución. Por tanto, la conectividad directa al DNS privado ya
está validada, pero el resolvedor configurado en el sistema PROD todavía no se ha
corregido ni validado.

**Pendiente:** revisar en PROD el estado de `dhcpcd`, su configuración persistente,
`/etc/network/interfaces`, el enlace y contenido de `/etc/resolv.conf` y los
servicios de resolución activos. No se han cambiado todavía los resolvers del host.
No se ha descargado la imagen OJS del Registry ni iniciado OJS/MariaDB en PROD.


### Revisión de configuración persistente DNS en PROD (2-dic-2026)

Después de validar las consultas DNS directas a OPNsense por UDP y TCP, se revisó
la configuración de red de solo lectura en `produccion`:

- La unidad `dhcpcd.service` no existe: `systemctl` respondió
  `Unit dhcpcd.service could not be found.`
- No se encontró contenido en la ubicación de configuración DHCP client consultada.
- `/etc/network/interfaces` define `ens15f0` como interfaz estática,
  dirección `10.129.101.2/28`, gateway `10.129.101.1` y
  `dns-nameservers 10.129.101.1 8.8.8.8`.
- Sin embargo, `/etc/resolv.conf` es un archivo regular
  (`root:root`, modo `0644`) cuya cabecera indica
  `# Generated by dhcpcd`. Su contenido efectivo conserva el dominio de búsqueda
  `produccion.encit.unam.mx` y los resolvers institucionales
  `132.248.10.2` y `132.248.204.1`; no contiene los DNS declarados en
  `/etc/network/interfaces`.
- La salida de estado de servicios recibida contiene cuatro estados
  (`inactive`, `inactive`, `active`, `inactive`), pero no incluye los nombres
  de las unidades en el bloque compartido; no es posible atribuir esos estados a
  servicios concretos.

**Conclusión:** existe una discrepancia entre los DNS declarados en la configuración
estática de `ens15f0` y los servidores que aparecen en `/etc/resolv.conf`.
La consulta directa a `10.129.101.1` ya funciona por UDP y TCP, pero la resolución
normal del sistema todavía no está demostrada. La cabecera de `resolv.conf` por sí
sola no permite concluir qué proceso lo administra actualmente, especialmente porque
`dhcpcd.service` no existe.

**Siguiente diagnóstico:** identificar el gestor de red/resolución realmente activo y
el origen de `/etc/resolv.conf` antes de modificarlo. No reemplazar el archivo ni
cambiar servicios a ciegas. La configuración deseada para resolver los nombres
internos debe usar el DNS privado de OPNsense en VLAN 51 (`10.129.101.1`);
no se debe publicar `*.infra.encit.unam.mx` ni introducir dependencias hacia
resolvers externos para esos nombres.

No se modificaron archivos de red, resolvers, rutas ni servicios en PROD. Tampoco se
descargó la imagen OJS del Registry ni se iniciaron contenedores OJS/MariaDB.


### Identificación del gestor de red y estado de resolv.conf en PROD (2-dic-2026)

La inspección de solo lectura en `produccion` aportó estos resultados:

- `/etc/resolv.conf` es un archivo regular, no un enlace simbólico; propietario
  `root:root`, modo `0644`, tamaño 195 bytes. Su fecha de modificación es
  10-ago-2026 14:13 y no ha cambiado durante las comprobaciones del 2-dic.
- `networking.service` aparece como `active (exited)`; `systemd-networkd`
  está `inactive (dead)`. NetworkManager y ConnMan aparecen como unidades
  `not-found`.
- `systemd-timesyncd.service` está activo, pero corresponde a sincronización de
  tiempo, no acredita que gestione DNS.
- Los paquetes instalados que aparecieron en la búsqueda son `ifupdown` y
  `dhcpcd-base`. No aparece instalado `resolvconf`, `openresolv` ni
  `systemd-resolved`.
- No existe la unidad `dhcpcd.service` y no se observó proceso `dhcpcd` ni
  `systemd-resolved` en la lista de procesos compartida.

La evidencia apunta a una configuración de red basada en `ifupdown` con
`networking.service`, mientras que `/etc/resolv.conf` conserva contenido antiguo
y una cabecera heredada que menciona dhcpcd. La opción `dns-nameservers` declarada
en `/etc/network/interfaces` no se refleja en el archivo efectivo. Con los datos
disponibles no se identifica ningún servicio activo que esté actualizando ese archivo;
tampoco se debe inferir que el paquete `dhcpcd-base` por sí solo esté ejecutando
un cliente DHCP.

**Pendiente:** inspeccionar los hooks de ifupdown, los scripts de red locales y la
configuración relacionada con DNS para determinar cómo hacer persistente el uso del
DNS privado OPNsense de VLAN 51 (`10.129.101.1`). No se debe instalar paquetes,
reemplazar `/etc/resolv.conf` ni reiniciar la red hasta identificar el mecanismo
adecuado y planear una validación que preserve el acceso remoto.

No se modificaron archivos, paquetes, servicios ni configuración de red en PROD.


### Inspección inicial de hooks ifupdown en PROD (2-dic-2026)

La inspección de solo lectura de `/etc/network` mostró los directorios
`if-down.d`, `if-post-down.d`, `if-pre-up.d`, `if-up.d` e
`interfaces.d). En los directorios de hooks se encontraron dos scripts ejecutables:

- `/etc/network/if-up.d/resolved` (4655 bytes).
- `/etc/network/if-down.d/resolved` (759 bytes).

La búsqueda de texto en `/etc/network`, `/etc/dhcp` y `/etc/systemd`
no encontró referencias adicionales a `resolv.conf`, `dns-nameservers`,
`resolvconf` o `dhcpcd`, aparte de la directiva `dns-nameservers` en
`/etc/network/interfaces`. El comando `ifquery ens15f0` no está disponible
(`command not found`).

La presencia de scripts llamados `resolved` no demuestra por sí sola que
`systemd-resolved` esté instalado o activo, ni permite determinar qué paquete
instaló los scripts. Sus propietarios de paquete y contenido aún no se han
inspeccionado.

**Pendiente:** identificar los paquetes propietarios (por ejemplo, mediante
`dpkg -S`) y leer ambos scripts, junto con sus metadatos. No modificar ni ejecutar
los hooks manualmente hasta entender su función. No se han cambiado archivos,
paquetes, servicios ni configuración de red en PROD.


### Resultado de inspección de hooks ifupdown en PROD (2-dic-2026)

La inspección confirmó que ambos scripts pertenecen al paquete Debian `ifupdown`:

- `/etc/network/if-up.d/resolved` (4665 bytes, ejecutable, `root:root`).
- `/etc/network/if-down.d/resolved` (759 bytes, ejecutable, `root:root`).

El contenido del hook `if-up` indica que sólo entrega los datos DNS de ifupdown a
`systemd-resolved` cuando `systemctl is-enabled systemd-resolved` tiene éxito.
Lee las variables `IF_DNS_NAMESERVERS`, `IF_DNS_NAMESERVER`,
`IF_DNS_DOMAIN` e `IF_DNS_SEARCH`, crea estado bajo
`/run/network` y `/run/systemd/resolve/netif`, y usa `resolvectl`
si el servicio está activo. El hook `if-down` elimina ese estado y revierte
la configuración de la interfaz en `systemd-resolved`.

Por tanto, estos hooks no administran directamente el archivo
`/etc/resolv.conf`. Su función está condicionada a que
`systemd-resolved` esté habilitado. Como las comprobaciones anteriores no
encontraron instalado ni activo ese servicio, no hay evidencia de que los hooks
estén aplicando actualmente la directiva `dns-nameservers` de
`/etc/network/interfaces`.

**Conclusión:** se identificó el propósito de los hooks, pero no el proceso que
originó el contenido actual de `/etc/resolv.conf`. El archivo continúa siendo
regular, con cabecera heredada de dhcpcd y resolvers institucionales; su origen
operativo sigue sin determinarse. No modificar el archivo ni habilitar/instalar
un gestor DNS hasta elegir y validar el mecanismo persistente apropiado para PROD,
manteniendo como DNS para nombres internos la dirección OPNsense de VLAN 51
(`10.129.101.1`).

**Siguiente comprobación:** revisar el estado habilitado/activo de
`systemd-resolved`, la propiedad del archivo `/etc/resolv.conf` según
`dpkg -S`, los atributos del archivo y las referencias restantes a
`dhcpcd` en la configuración del sistema. No ejecutar manualmente los hooks.
No se modificaron archivos, paquetes, servicios ni configuración de red en PROD.


### Confirmación de estado residual de resolv.conf en PROD (2-dic-2026)

La comprobación adicional en `produccion` confirmó:

- `systemd-resolved` responde `not-found` al consultar si está habilitado y
  no existe la unidad `systemd-resolved.service`.
- `dpkg -S /etc/resolv.conf` no encontró ningún paquete propietario.
- `/etc/resolv.conf` sigue siendo un archivo regular `root:root`, modo
  `0644`, tamaño 195 bytes y última modificación 10-ago-2026 14:13.
  `lsattr` mostró el atributo `e` (extents); no mostró el atributo
  inmutable `i`.
- La búsqueda de procesos no mostró procesos `dhcpcd`, `resolv` ni
  `network` en ejecución.
- Las únicas referencias restantes a dhcpcd encontradas en `/etc` fueron
  la cabecera del propio `/etc/resolv.conf`, el archivo de ejemplo
  `/etc/dhcpcd.conf` y la cuenta de sistema `dhcpcd` en
  `/etc/passwd` y `/etc/passwd-`.

**Conclusión:** no se identificó un servicio activo que gestione
`/etc/resolv.conf`, ni un paquete que sea propietario del archivo. La
cabecera `Generated by dhcpcd` es sólo contenido residual y no prueba que
dhcpcd esté ejecutándose. El atributo `e` no equivale a inmutabilidad. La
configuración DNS efectiva continúa sin resolverse; no se ha cambiado el
archivo ni la configuración de red.

**Siguiente comprobación:** inspeccionar, sin modificar, el contenido y
propietario de paquete de `/etc/dhcpcd.conf`, la versión/estado del paquete
`dhcpcd-base` y los registros de instalación/configuración disponibles.
Después se podrá decidir el mecanismo persistente adecuado para que PROD use
el DNS privado de OPNsense en VLAN 51 (`10.129.101.1`) para los nombres
internos. No instalar ni habilitar servicios, ni editar `resolv.conf`, en
esta etapa.


### Inspección de dhcpcd-base y sus registros en PROD (2-dic-2026)

La revisión de `/etc/dhcpcd.conf` y del paquete mostró:

- `/etc/dhcpcd.conf` pertenece a `dhcpcd-base`, es un archivo
  `root:root` modo `0644`, con fecha de modificación 25-dic-2025.
  Su contenido corresponde a la configuración de ejemplo distribuida por
  dhcpcd; no contiene una configuración específica para `ens15f0`.
- El paquete instalado es `dhcpcd-base 1:10.1.0-11+deb13u3`.
  `apt-cache policy` muestra la misma versión como candidata desde
  Debian trixie.
- El historial de dpkg registra la instalación de
  `dhcpcd-base 1:10.1.0-11+deb13u2` el 10-ago-2026 y su actualización a
  `1:10.1.0-11+deb13u3` ese mismo día.
- Las comprobaciones anteriores no encontraron unidad
  `dhcpcd.service`, proceso `dhcpcd` ni un gestor DNS activo asociado.

La presencia del paquete base y de su archivo de ejemplo no demuestra que el
cliente dhcpcd esté instalado como servicio ni que haya generado recientemente
`/etc/resolv.conf`. La cabecera del archivo sigue siendo evidencia de su
origen declarado, pero no de un proceso actualmente activo. No se identificó
todavía el procedimiento que dejó los resolvers institucionales en el archivo.

**Pendiente:** revisar los archivos instalados por `dhcpcd-base` y las
unidades/scripts que proporciona, para confirmar si el paquete base incluye
algún mecanismo ejecutable relacionado con la resolución DNS. También revisar
los metadatos de los archivos de red instalados. No instalar ni retirar
paquetes, no habilitar servicios y no modificar `/etc/resolv.conf` ni
`/etc/network/interfaces` en esta etapa.

No se realizaron cambios en PROD.


### Identificación del mecanismo de red y resolución en PROD (2-dic-2026)

La última inspección de solo lectura confirmó:

- `dhcpcd-base` instala `/usr/sbin/dhcpcd` y sus hooks, entre ellos
  `20-resolv.conf`; sin embargo, no aparece una unidad de servicio
  `dhcpcd` en `systemctl list-unit-files`, no se observó proceso
  `dhcpcd` y `command -v dhcpcd` no encontró el ejecutable en el
  `PATH` de la sesión. La presencia del binario en el paquete no implica
  que el cliente esté ejecutándose.
- `systemd-networkd.service` está `disabled`; no se encontró activo.
  `networking.service` está habilitado.
- `/etc/network/interfaces` no pertenece a ningún paquete según
  `dpkg -S`; es un archivo local `root:root`, modo `0644`, con
  modificación 12-nov-2026 18:01.
- `/etc/resolv.conf` tampoco pertenece a ningún paquete; es un archivo
  ASCII regular. Su SHA-256 observado es
  `6cadcd213c7cf0f67873ca307aa5196be0c82b2d39e76a95d994f8fd19438238`.

**Conclusión operativa:** la evidencia es consistente con un host que usa
configuración estática mediante ifupdown, con `/etc/resolv.conf` local y
residual. No se ha identificado un servicio activo que lo regenere. La
directiva `dns-nameservers` de ifupdown no está llegando al resolver del
sistema porque no se ha identificado un integrador DNS activo
(`resolvconf` o `systemd-resolved`). El hook `resolved` de ifupdown
pertenece al paquete y sólo actúa cuando `systemd-resolved` está habilitado.

Como alternativa de menor complejidad, se considera mantener
`/etc/resolv.conf` como archivo estático con el DNS privado de OPNsense
para VLAN 51 (`10.129.101.1`). Esto permitiría que las consultas internas
y externas pasen por el resolvedor administrado por ENCiT, siempre que
Unbound tenga la política de resolución/reenviadores adecuada. Antes de
aplicar ese cambio se requiere autorización expresa y una última comprobación
de que no exista un mecanismo externo que sobrescriba el archivo.

No se modificaron archivos, paquetes, servicios, rutas ni configuración de
red en PROD. No se ha descargado la imagen OJS del Registry ni iniciado
OJS/MariaDB en PROD.


### Validación de resolución DNS a través de OPNsense desde PROD (2-dic-2026)

Desde PROD se consultó directamente el resolver de VLAN 51
(`10.129.101.1`) y se obtuvieron respuestas satisfactorias:

- `git.infra.encit.unam.mx A`: `NOERROR`, respuesta autoritativa
  (`aa`) con `10.129.100.2`.
- `deb.debian.org A`: `NOERROR`, respuesta recursiva
  (`rd ra`), con CNAME `debian.map.fastlydns.net` y dirección
  `199.232.158.132`.
- `github.com A`: `NOERROR`, respuesta recursiva (`rd ra`) con
  dirección `140.82.114.3`.

Esto confirma que OPNsense resuelve desde PROD tanto el nombre privado
del Registry como nombres DNS públicos. El archivo actual
`/etc/resolv.conf` sigue apuntando a los resolvers institucionales
`132.248.10.2` y `132.248.204.1`; por ello, la causa del fallo de
resolución del sistema para `git.infra.encit.unam.mx` sigue siendo la
configuración local del resolver, no la capacidad de Unbound para resolver
ambas clases de nombres.

**Pendiente de autorización:** respaldar y cambiar `/etc/resolv.conf`
para que use `10.129.101.1` como resolver del host, seguido de validación
con `getent`, Docker y HTTPS al Registry. No se ha realizado ese cambio.


### Cambio de resolver DNS en PROD (2-dic-2026)

Tras autorización expresa, se respaldó y actualizó únicamente
`/etc/resolv.conf` en el host `produccion`.

- Antes del cambio, el archivo contenía el dominio de búsqueda
  `produccion.encit.unam.mx` y los resolvers institucionales
  `132.248.10.2` y `132.248.204.1`.
- Se creó el respaldo `/etc/resolv.conf.bak-20261202` mediante
  `cp -a`. El SHA-256 del archivo original y del respaldo coincidió:
  `6cadcd213c7cf0f67873ca307aa5196be0c82b2d39e76a95d994f8fd19438238`.
- El contenido nuevo quedó como:

  ```text
  search produccion.encit.unam.mx
  nameserver 10.129.101.1
  ```

- La comprobación posterior mostró propietario `root:root` y modo
  `0644`.

El cambio conserva el dominio de búsqueda y establece como único resolver
del host la interfaz DNS privada de OPNsense en VLAN 51. No se modificaron
`/etc/network/interfaces`, servicios, paquetes, rutas ni reglas de firewall.
La prueba anterior confirmó que este resolver responde desde PROD tanto para
`git.infra.encit.unam.mx` como para nombres públicos
(`deb.debian.org` y `github.com`).

**Pendiente de validación posterior:** comprobar la resolución normal del
sistema mediante `getent`, validar HTTPS al Registry con la CA interna y
repetir la descarga autenticada de la imagen OJS, verificando el digest
esperado. Hasta completar esas pruebas, no se considera validado el acceso
del daemon Docker al Registry. No se han iniciado contenedores OJS/MariaDB
en PROD.


#### Validación del resolver del sistema y HTTPS desde PROD (2-dic-2026)

Después del cambio de `/etc/resolv.conf`, las pruebas ejecutadas en
`produccion` confirmaron:

- `getent ahostsv4 git.infra.encit.unam.mx` devolvió
  `10.129.100.2`.
- `getent ahostsv4 deb.debian.org` resolvió mediante CNAME a
  `debian.map.fastlydns.net`, con dirección
  `199.232.158.132`.
- `curl https://git.infra.encit.unam.mx/` devolvió
  `HTTP=200 TLS_VERIFY=0`, validando HTTPS con el almacén de confianza
  del sistema y la resolución normal, sin `--resolve`.
- El archivo efectivo conserva `search produccion.encit.unam.mx` y
  contiene como único servidor `nameserver 10.129.101.1`.

**Resultado:** la resolución DNS normal del host PROD funciona para el
nombre privado del Registry y para un nombre público; HTTPS a Gitea funciona
con validación TLS correcta. Queda validado el resolver del sistema, no aún
la resolución/HTTPS desde el daemon Docker ni la descarga de la imagen.

**Pendiente:** repetir la descarga autenticada de
`git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6` desde PROD y comprobar
que el ID/digest coincide con
`sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`.
No iniciar contenedores OJS/MariaDB en esta etapa.


### Confianza TLS de Docker y descarga verificada de OJS en PROD (2-dic-2026)

Tras cambiar el resolver del host, el primer intento de acceso al Registry mediante
Docker falló por confianza TLS:

```text
tls: failed to verify certificate: x509: certificate signed by unknown authority
```

El diagnóstico de solo lectura confirmó que el servidor presenta el certificado
`CN=*.infra.encit.unam.mx`, emitido por `ENCiT Internal Root CA`; OpenSSL devolvió
`Verify return code: 0 (ok)`. La CA ya estaba instalada en el almacén del sistema
y `curl https://git.infra.encit.unam.mx/v2/` devolvió
`HTTP=401 TLS_VERIFY=0`, respuesta esperada sin autenticación y con TLS validado.
No existía un directorio específico de certificados de Docker para el Registry.

Tras autorización expresa, se creó
`/etc/docker/certs.d/git.infra.encit.unam.mx/` y se instaló la CA validada como
`ca.crt`, propietario `root:root`, modo `0644`, tamaño 1960 bytes. El SHA-256
del archivo instalado coincidió con el origen:
`3dd2b8219386495e2f651b1d091e83007191a07f6a4618cc762f7d56e6feceb5`.
La huella SHA-256 del certificado X.509 coincide con la CA interna previamente
validada:
`C6:62:ED:C2:95:2C:23:50:DC:FC:78:3E:30:76:6E:B4:69:18:6A:B6:57:A6:40:36:84:6C:54:36:66:23:F3:B7`.
Docker permaneció activo; no fue necesario reiniciar el daemon.

Después de instalar la CA específica de Docker, la autenticación al Registry y
la descarga de la imagen terminaron correctamente. La inspección local devolvió:

```text
ID=sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071
RepoDigest=git.infra.encit.unam.mx/encit/revista@sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071
RESULTADO=OK: ID coincide con el esperado
```

La sesión de Registry se cerró con `docker logout`. La imagen queda descargada
localmente en PROD y su ID y digest coinciden exactamente con el artefacto publicado
desde TEST.

**Resultado:** quedan validados desde PROD la resolución DNS normal, la confianza
TLS del sistema y de Docker, la autenticación al Registry y la descarga íntegra de
la imagen OJS 3.5.0-6 esperada. No se inició ni recreó ningún contenedor OJS/MariaDB,
no se levantaron servicios ni se desplegó la aplicación. La imagen descargada no
equivale a una instalación o puesta en producción.


## Referencia operativa del Compose y validaciones ya completadas (2-dic-2026)

### Fuente de verdad del despliegue

El Compose utilizado por el flujo de infraestructura no está en la raíz del checkout
ni en el repositorio de aplicación OJS. Está versionado en el repositorio Gitea
`encit/encit-infrastructure`, dentro del checkout de infraestructura, en:

- `repos/revista/deploy/production/docker-compose.yml`
- `repos/revista/deploy/production/.env.example`

La identidad del checkout inspeccionado el 2-dic-2026 fue
`/srv/encit/data/jenkins/home/workspace/prueba-gitea`, remoto
`http://gitea:3000/encit/encit-infrastructure.git`, rama `main`,
HEAD `a75ab4ed642f7c890098356790ad822661c37ec5`. El SHA-256 observado
del Compose de producción fue
`099b61bb57c18e5bf5abe516f64416bcbe314100341252822862b937bb36cfab`.

Para futuras revisiones, usar esas rutas versionadas como referencia. No buscar
`deploy/production/docker-compose.yml` desde la raíz del checkout de infraestructura,
ni confundir este repositorio con `encit/revista`, que contiene la implementación
de la imagen OJS. No pedir nuevamente al administrador que identifique la ubicación
del Compose mientras no cambie la estructura del repositorio.

### Reconciliación de Compose: Gitea operativo frente al espejo GitHub (2-dic-2026)

La inspección del checkout Jenkins de Gitea encit/encit-infrastructure confirmó
la fuente operativa y la ruta:
repos/revista/deploy/production/docker-compose.yml, relativa a la raíz del
repositorio maestro. El checkout observado fue
/srv/encit/data/jenkins/home/workspace/prueba-gitea, remoto
http://gitea:3000/encit/encit-infrastructure.git, rama main,
HEAD a75ab4ed642f7c890098356790ad822661c37ec5. El SHA-256 observado del Compose
en ese checkout fue
099b61bb57c18e5bf5abe516f64416bcbe314100341252822862b937bb36cfab.

**No confundir ese archivo con la copia del PR GitHub** Lukisimas/encit
en repos/revista/deploy/production/docker-compose.yml. Son repositorios y
commits diferentes. La copia GitHub del PR tiene cambios de MariaDB por digest y
aislamiento de red que no se deben dar por aplicados en Gitea ni en PROD. La
inspección de la copia del PR no sustituye la lectura del checkout Jenkins.

En el Compose del checkout Gitea inspeccionado se observaron estas diferencias
respecto del artefacto y arquitectura aprobados:

1. MariaDB usa la etiqueta flotante mariadb:11.8, sin versión/digest fijado.
2. Web/worker/scheduler usan la referencia ${REGISTRY}/encit/ojs:${IMAGE_TAG}, pero la
   imagen descargada y verificada en PROD es
   git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6. La plantilla de
   producción todavía contiene IMAGE_TAG=3.5.0-5-REPLACE_WITH_TESTED_TAG.
3. worker y scheduler también están conectados a encit_prod_edge, además de
   ojs_internal. La intención arquitectónica es que sólo web se conecte a edge.

Estos resultados corresponden exclusivamente al checkout Gitea/commit indicado.
No modificar ni ejecutar Compose desde esta revisión. Las copias de GitHub, Gitea
y el host no deben considerarse equivalentes sin comparar sus commits y archivos.

### Validaciones que ya no deben repetirse

A fecha 2-dic-2026, para la imagen exacta
`git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6` ya quedaron validados en PROD:

- Resolución DNS del sistema para el Registry interno y un nombre público mediante
  el DNS privado de OPNsense en VLAN 51 (`10.129.101.1`).
- HTTPS a Gitea con validación TLS correcta usando la CA interna.
- Confianza TLS del daemon Docker para `git.infra.encit.unam.mx`.
- Autenticación al Registry, descarga y coincidencia del ID/RepoDigest con
  `sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071`.

No repetir pruebas DNS, `curl` TLS, instalación/verificación de CA, `docker login`
ni `docker pull` para el mismo host, Registry y digest, salvo que cambie alguno
de esos componentes o aparezca un error nuevo. La imagen ya está descargada en PROD.

### Siguiente preflight acotado

Antes de cualquier despliegue, resolver únicamente las tres discrepancias de Compose
anteriores y después realizar una validación estática única con el archivo
`.env` real de producción, sin imprimir sus valores:

- Confirmar que las referencias de imagen coinciden con el artefacto aprobado y que
  MariaDB queda fijada a versión/digest.
- Confirmar que sólo `web` se conecta a `encit_prod_edge`.
- Ejecutar `docker compose config --quiet` (con el `.env` real) para validar
  interpolación y estructura, sin mostrar la configuración expandida ni secretos.
- Verificar por inspección que la imagen OJS requerida ya está local y que los
  directorios persistentes documentados existen. No recrear directorios ni repetir
  comprobaciones de permisos si no hay cambios en rutas/UID/GID.

Estas comprobaciones no autorizan el despliegue. No generar configuración OJS,
no crear/modificar secretos, no ejecutar `docker compose up` y no iniciar
contenedores hasta recibir autorización específica.


## Precedencia de repositorios y configuración operativa (2-dic-2026)

- **Gitea encit/encit-infrastructure:** fuente operativa de Compose, plantillas
  .env.example, Jenkinsfile y configuración de proxy. Ruta de Revista Xitle:
  repos/revista/deploy/<entorno>/, relativa a la raíz del repositorio.
- **Gitea encit/revista:** implementación de la imagen OJS (Dockerfile,
  PHP/Apache y scripts de imagen). No es la fuente del Compose maestro.
- **GitHub Lukisimas/encit:** documentación, evidencias y espejo para revisión.
  Los archivos del PR no se aplican automáticamente a Gitea ni al servidor.

Para cada revisión futura, identificar una vez el checkout Jenkins con
git rev-parse --show-toplevel, git remote -v, git branch --show-current y
git rev-parse HEAD. Después usar la ruta canónica del manifiesto desde esa raíz y
registrar SHA del archivo. No volver a pedir la ubicación del Compose ni repetir
el inventario de estructura si no cambió el repositorio, pipeline, rama o commit.

### Corrección de discrepancias de análisis anteriores

El análisis del 2-dic-2026 que atribuyó al Compose de producción MariaDB fijada por
digest y workers/scheduler aislados se basó en la copia de GitHub del PR, no en el
Compose operativo de Gitea. Esas correcciones existen en la copia del PR, pero no
están demostradas en el checkout Gitea inspeccionado. Por tanto, permanecen como
pendientes de aplicar al repositorio operativo, con revisión y autorización
específicas. No afirmar que están desplegadas.

La imagen OJS sí está descargada y verificada en PROD:
git.infra.encit.unam.mx/encit/revista:ojs-3.5.0-6, ID/RepoDigest
sha256:3ee56246e3f00b8089d038fcfc20db5351025010bb280d02f782fdb9c5050071.
No repetir DNS/TLS/login/pull para el mismo Registry y digest salvo cambio o error nuevo.
