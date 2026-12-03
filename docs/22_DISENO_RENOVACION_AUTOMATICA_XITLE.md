# Diseño de renovación automática y recarga controlada de Nginx para Xitle

**Fecha del diseño:** 1 de diciembre de 2026  
**Última validación:** 1 de diciembre de 2026  
**Host objetivo:** `produccion`  
**Nombre:** `xitle.encit.unam.mx`  
**Método ACME:** Let's Encrypt HTTP-01 con webroot  
**Directorio de trabajo:** `/srv/encit/platform/production`

## 1. Estado y alcance

El certificado público fue emitido mediante HTTP-01 webroot y se validó desde una estación externa. El proxy Nginx publica TCP/80 y TCP/443, redirige HTTP a HTTPS y presenta el certificado con cadena de confianza válida.

El diseño propone una renovación periódica ejecutada por un servicio `systemd` y una recarga de Nginx condicionada a que el certificado realmente cambie. El procedimiento `certbot renew --dry-run` ya se ejecutó satisfactoriamente el 1 de diciembre de 2026; la evidencia se registra en la sección 8.

**Alcance actual:** se ha validado el flujo ACME de staging, pero todavía no se han instalado scripts ni unidades systemd, no se ha habilitado un timer y no se ha probado una renovación real seguida de recarga. No se ha modificado el host para automatizar este proceso.

## 2. Decisión de arquitectura

Se propone usar un servicio `systemd` de tipo `oneshot` y un timer diario en el host, ejecutando Certbot en un contenedor efímero. No se instalará Certbot como paquete del host.

Flujo:

1. El timer inicia el servicio como root.
2. Un script de host adquiere un bloqueo con `flock` para impedir ejecuciones simultáneas.
3. El script obtiene la huella SHA-256 del certificado vigente.
4. Ejecuta `certbot renew --non-interactive` en un contenedor con imagen fijada por digest, montando el estado persistente y el webroot.
5. Compara la huella del certificado después de Certbot.
6. Si no cambió, registra que no hubo renovación y termina sin tocar Nginx.
7. Si cambió, ejecuta `nginx -t` dentro del proxy. Sólo si la validación es correcta, solicita `nginx -s reload` dentro del mismo contenedor.
8. El resultado y los errores quedan registrados en el journal de systemd.

El contenedor Certbot no necesita acceso al socket Docker. La orquestación y la recarga se hacen desde el host mediante el cliente Docker, con privilegios root.

## 3. Rutas, imagen y permisos

| Elemento | Valor |
|---|---|
| Directorio Compose | `/srv/encit/platform/production` |
| Estado Certbot | `/srv/encit/platform/production/letsencrypt` |
| Webroot ACME | `/srv/encit/platform/production/acme-webroot` |
| Certificado | `letsencrypt/live/xitle.encit.unam.mx/fullchain.pem` |
| Imagen Certbot | `certbot/certbot@sha256:c5698da859429ccee0fcc299a8000368198222d1f9e789ab6e388b491e8ce06d` |
| Servicio Compose | `proxy` |
| Contenedor proxy observado | `encit-production-platform-proxy-1` |

El estado Certbot se observó como `root:root` modo `0700`; debe conservarse. El script y las unidades systemd deberán pertenecer a root y no ser modificables por usuarios no privilegiados. No se copiarán certificados, llaves privadas, cuentas ACME ni archivos de renovación al repositorio.

La imagen Certbot debe permanecer fijada por digest y ejecutarse con `--pull never`. Una actualización de imagen será un cambio separado: descargar una referencia nueva, verificarla, ejecutar pruebas y actualizar explícitamente el diseño/configuración.

## 4. Ejecución propuesta de Certbot

El servicio ejecutará conceptualmente el siguiente comando desde el host:

```bash
docker run --rm --pull never --network bridge \
  -v /srv/encit/platform/production/letsencrypt:/etc/letsencrypt \
  -v /srv/encit/platform/production/acme-webroot:/var/www/certbot \
  certbot/certbot@sha256:c5698da859429ccee0fcc299a8000368198222d1f9e789ab6e388b491e8ce06d \
  renew --non-interactive
```

El contenedor monta el estado con escritura porque Certbot debe actualizar archivos y enlaces de la renovación. El webroot también se monta con escritura para publicar temporalmente los tokens. Nginx conserva ambos montajes como sólo lectura. El contenedor no publica puertos y no monta `/var/run/docker.sock`.

La renovación conserva la configuración de autenticador y webroot almacenada por Certbot durante la emisión inicial. El proxy debe permanecer activo para servir el challenge HTTP-01 desde TCP/80. La excepción `/.well-known/acme-challenge/` se conserva en el vhost aunque el resto de HTTP redirija a HTTPS.

Certbot decide cuándo renovar según la política de renovación de la versión instalada; la tarea diaria no fuerza una emisión diaria. Con la política predeterminada, Certbot intenta renovar cuando el certificado entra en su ventana de renovación.

## 5. Detección de renovación y recarga

No se recomienda recargar Nginx en cada ejecución del timer. El script comparará la huella SHA-256 del certificado hoja antes y después de Certbot, obtenida de `fullchain.pem` con OpenSSL.

- Huellas iguales: no hubo sustitución del certificado; no se recarga Nginx.
- Huellas distintas: Certbot renovó/sustituyó el certificado; se valida Nginx y se recarga.
- Certbot devuelve error: el script termina con error y no recarga.
- Certificado nuevo presente pero `nginx -t` falla: no se recarga; el proceso Nginx que ya estaba ejecutándose conserva la configuración/certificado que tenía cargados. El servicio systemd debe quedar en estado fallido para revisión.

La recarga propuesta es:

```bash
docker compose --project-directory /srv/encit/platform/production \
  exec -T proxy nginx -t

docker compose --project-directory /srv/encit/platform/production \
  exec -T proxy nginx -s reload
```

Se utiliza `reload`, no `restart` ni `compose up`: Nginx valida la configuración y reemplaza sus workers de forma controlada, evitando detener el contenedor. Si el proxy no está en ejecución, la tarea falla de forma visible y no intenta iniciarlo automáticamente.

La detección por huella es deliberadamente sencilla para una única línea de certificado. Si en el futuro se administran varias líneas, deberá generalizarse la detección por cada certificado y asociar cada uno con su servicio consumidor.

## 6. Unidades systemd propuestas

### Servicio

Ruta propuesta: `/etc/systemd/system/encit-certbot-renew.service`.

```ini
[Unit]
Description=Renovación Let's Encrypt de Xitle y recarga controlada de Nginx
Requires=docker.service
After=docker.service

[Service]
Type=oneshot
User=root
Group=root
UMask=0077
ExecStart=/usr/local/sbin/encit-certbot-renew.sh
TimeoutStartSec=15min
```

### Timer

Ruta propuesta: `/etc/systemd/system/encit-certbot-renew.timer`.

```ini
[Unit]
Description=Comprobación diaria de renovación del certificado Xitle

[Timer]
OnCalendar=*-*-* 03:17:00
RandomizedDelaySec=45m
Persistent=true
Unit=encit-certbot-renew.service

[Install]
WantedBy=timers.target
```

El horario es una propuesta en la zona horaria local configurada en el host. La aleatorización evita que el servicio se ejecute siempre exactamente al mismo segundo. `Persistent=true` permite recuperar una ejecución perdida mientras el host estuvo apagado. El servicio no se ejecuta en paralelo gracias al bloqueo del script.

## 7. Requisitos del script de host

Ruta propuesta: `/usr/local/sbin/encit-certbot-renew.sh`.

El script final deberá:

- Usar Bash estricto (`set -Eeuo pipefail`) y rutas absolutas.
- Verificar que Docker, el plugin Docker Compose, OpenSSL, `flock`, `sed` y `date` estén disponibles.
- Comprobar que los directorios de estado/webroot y el certificado existan.
- Adquirir un bloqueo exclusivo, por ejemplo `/run/lock/encit-certbot-renew.lock`.
- Capturar la huella SHA-256 del certificado hoja antes de la renovación.
- Ejecutar Certbot con la imagen fijada por digest, `--pull never`, red Docker con salida a Internet y montajes explícitos.
- Propagar el código de error de Certbot.
- Capturar la huella posterior y verificar que el certificado nuevo se puede leer.
- Si cambió la huella, validar `nginx -t` y después ejecutar `nginx -s reload` usando `docker compose exec -T proxy`.
- Propagar cualquier fallo de validación o recarga para que systemd registre el servicio como fallido.
- No imprimir el contenido de llaves, tokens ACME, credenciales ni archivos de configuración privados.

Permisos propuestos: propietario `root:root`, modo `0750` para el script; unidades systemd `root:root`, modo `0644`. El archivo de bloqueo queda bajo `/run/lock`. No se requiere archivo `.env`.

### Artefactos preparados en el repositorio

Los tres artefactos de implementación se añadieron a la rama PR:

- `repos/infrastructure/production/scripts/encit-certbot-renew.sh`: script de renovación, bloqueo, comparación de huella SHA-256, validación de vigencia y recarga condicional.
- `repos/infrastructure/production/systemd/encit-certbot-renew.service`: unidad `oneshot`, dependiente de Docker y conectividad de red, con tiempo máximo de 20 minutos.
- `repos/infrastructure/production/systemd/encit-certbot-renew.timer`: comprobación diaria a las 03:17 hora local, con aleatorización de 45 minutos y recuperación de ejecuciones perdidas.

El script usa la imagen Certbot fijada por digest, `--pull never`, red Docker bridge, estado y webroot montados explícitamente, y no monta el socket Docker dentro del contenedor Certbot. Si no cambia la huella del certificado, termina sin recargar Nginx. Si cambia, comprueba vigencia, ejecuta `nginx -t` y sólo entonces solicita `nginx -s reload`.

**Validación realizada sobre el artefacto:** `bash -n` sobre el script preparado: correcto. Las unidades systemd y el comportamiento operativo todavía deben validarse en el host. Los archivos están versionados en GitHub; no se han instalado en `produccion`, no se ha ejecutado el script y el timer no está habilitado.

**Revisión previa de materialización en producción (1-dic-2026):** los tres archivos copiados al directorio de trabajo del host no coincidían en tamaño con los artefactos versionados. `bash -n` sobre el script copiado terminó con código 0. `systemd-analyze verify` informó que `ExecStart=/usr/local/sbin/encit-certbot-renew.sh` no era ejecutable porque el archivo aún no estaba instalado en esa ruta; por ello, esta ejecución no permite declarar validada la unidad de servicio. `systemd-analyze calendar` reconoció `*-*-* 03:17:00`. No se instalaron archivos ni se habilitó el timer.

El script versionado se corrigió para comprobar explícitamente las dependencias `date` y `docker compose version`, además de `docker`, `openssl`, `flock` y `sed`. Antes de instalar, se debe volver a materializar esta versión y comprobar su SHA-256, ejecutar `bash -n` y validar ambas unidades después de proporcionar temporalmente el ejecutable esperado o una vez instalado el script, sin habilitar el timer.

## 8. Pruebas previas y resultado de renew --dry-run

### Prueba de renovación simulada (1-dic-2026)

El administrador ejecutó en `produccion` el siguiente procedimiento, desde `/srv/encit/platform/production`:

```bash
sudo docker run --rm \
  --name certbot-renew-dry-run \
  -v "$PWD/letsencrypt:/etc/letsencrypt" \
  -v "$PWD/acme-webroot:/var/www/certbot" \
  certbot/certbot@sha256:c5698da859429ccee0fcc299a8000368198222d1f9e789ab6e388b491e8ce06d \
  renew --dry-run --cert-name xitle.encit.unam.mx
```

La salida reportada por Certbot incluyó:

- `Processing /etc/letsencrypt/renewal/xitle.encit.unam.mx.conf`.
- `Account registered.`
- `Simulating renewal of an existing certificate for xitle.encit.unam.mx`.
- `Congratulations, all simulated renewals succeeded`.
- El archivo `/etc/letsencrypt/live/xitle.encit.unam.mx/fullchain.pem` fue reportado como exitoso.
- Código de salida del procedimiento: `0`.

Durante la ejecución, Certbot informó que el certificado aún no estaba en ventana de renovación y que aplicaría un retardo aleatorio de aproximadamente 320.5 segundos antes de simular la renovación. La ejecución concluyó después de esa espera.

**Conclusión:** la configuración de renovación persistida por Certbot, la imagen fijada por digest y el flujo HTTP-01 webroot pudieron completar una renovación simulada en el entorno de staging de Let's Encrypt. El resultado valida el flujo ACME de prueba sin forzar la sustitución del certificado público.

**Límites de esta evidencia:** no se ejecutó una renovación real de producción; no se comparó la huella del certificado antes y después; no se probó el script propuesto, la unidad systemd, el timer ni la recarga de Nginx. El proxy no se reinició ni recreó como parte de esta prueba. El dry-run no demuestra que la automatización esté instalada o habilitada.

### Comprobaciones obligatorias antes de instalar el timer

1. Confirmar que el proxy permanece `Up`, TCP/80 y TCP/443 siguen publicados y HTTPS conserva `TLS_VERIFY=0`.
2. Materializar y revisar el script y las unidades en el host antes de instalarlos.
3. Ejecutar el script una vez manualmente cuando se haya instalado; si el certificado no está dentro de la ventana de renovación, debe registrar que no hubo renovación y no recargar Nginx.
4. Probar por separado `nginx -t` y una recarga controlada sólo cuando se autorice esa prueba.
5. Comprobar los registros del servicio y del timer con `systemctl status`, `systemctl list-timers` y `journalctl -u encit-certbot-renew.service`.

El dry-run usa el entorno de staging de Let's Encrypt y no debe confundirse con una renovación real del certificado público. No se debe forzar una renovación real sólo para probar el timer.

## 9. Operación, fallos y monitoreo

- El journal de systemd será el registro principal de cada ejecución.
- Una ejecución fallida debe ser visible como estado `failed`; no debe ocultarse con `|| true`.
- Debe revisarse periódicamente `systemctl list-timers encit-certbot-renew.timer` y el journal.
- La cuenta de Let's Encrypt tiene el correo administrativo registrado, pero no se debe asumir que los avisos de expiración sustituyen el monitoreo local del timer.
- Debe definirse una alerta operativa para fallos repetidos o para un certificado que entre en su ventana crítica sin renovarse. El mecanismo de notificación institucional todavía no está definido.
- Si falla la recarga después de una renovación, comprobar primero `nginx -t`, permisos/lectura del certificado y estado del proxy. No reiniciar ni recrear el proxy automáticamente.
- Si falla HTTP-01, comprobar DNS público, llegada TCP/80, publicación del webroot y que el vhost mantenga la excepción del challenge.
- No cambiar reglas de firewall/NAT como parte del timer.

## 10. Instalación futura y control de cambios

Una vez validado el dry-run, se puede avanzar a materializar el script y las unidades en el host, inicialmente sin habilitar el timer. Después de una ejecución manual satisfactoria y revisión de logs, se habilitará el timer mediante autorización operativa específica.

La implementación debe documentarse en la rama PR antes de afirmar que existe automatización. La habilitación del timer y la prueba de recarga deben registrarse con sus salidas reales. No ejecutar `systemctl enable --now`, no crear archivos bajo `/etc/systemd/system` y no instalar el script durante esta fase de diseño.

## 11. Estado

- Certificado Let's Encrypt emitido y validado externamente.
- HTTP-01 webroot público validado.
- Nginx HTTPS activo y validado externamente.
- Imagen Certbot disponible localmente y fijada por digest.
- `certbot renew --dry-run --cert-name xitle.encit.unam.mx`: **ejecutado satisfactoriamente el 1-dic-2026, código 0**.
- Script de renovación/recarga: preparado en la rama PR y validado sintácticamente con `bash -n`; no instalado ni ejecutado en producción.
- Servicio y timer systemd: preparados en la rama PR; no instalados ni habilitados.
- Recarga controlada posterior a una renovación: pendiente de prueba.
- Monitoreo/alerta institucional: pendiente de definir.


**Inspección de formato de los archivos materializados (1-dic-2026):** el administrador confirmó que los tres archivos de trabajo están codificados como texto UTF-8, sin caracteres CR y sin BOM UTF-8. El script se identifica como Bash y conserva la marca de ejecutable en el archivo; las unidades son texto UTF-8. Tamaños y SHA-256 observados en el host:

| Archivo | Bytes | SHA-256 observado |
|---|---:|---|
| `scripts/encit-certbot-renew.sh` | 3160 | `4869b3a09616019e354d7165ebe807f44be5ffed9f348e01b7b2802db82bd54d` |
| `systemd/encit-certbot-renew.service` | 306 | `cb3ff930eb3bcf1e814c6a78b151ad8f17c5a1457da8997aee1ca0a9e040946b` |
| `systemd/encit-certbot-renew.timer` | 235 | `10cce15c1e3a6ffd03e62400e8eda334aefbaa2cdc450a293aca0399a7413728` |

La versión actualizada del script pasó `bash -n` con código 0 y se comprobó que incluye `date` entre las dependencias requeridas y ejecuta `docker compose version` como preflight. Los SHA-256 y tamaños anteriores son evidencia de los archivos locales; todavía no se ha demostrado que las unidades locales coincidan byte por byte con los blobs de GitHub. La ausencia de CR/BOM descarta esos formatos como explicación de las diferencias de tamaño, pero no identifica por sí sola su causa.

**Estado operativo sin cambios:** los tres archivos continúan sin instalarse en sus destinos; el servicio no se ha validado satisfactoriamente con `systemd-analyze verify` porque `ExecStart` apunta al script aún no instalado; el timer no está habilitado ni activo. No se ejecutó la renovación ni se recargó/reinició Nginx.


### Corrección de comparación criptográfica de artefactos (1-dic-2026)

Se compararon los SHA-256 calculados en `produccion` con los SHA-256 de los contenidos recuperados directamente de esta rama PR. Los tres valores coinciden exactamente:

| Archivo | SHA-256 | Resultado |
|---|---|---|
| `scripts/encit-certbot-renew.sh` | `4869b3a09616019e354d7165ebe807f44be5ffed9f348e01b7b2802db82bd54d` | Coincide |
| `systemd/encit-certbot-renew.service` | `cb3ff930eb3bcf1e814c6a78b151ad8f17c5a1457da8997aee1ca0a9e040946b` | Coincide |
| `systemd/encit-certbot-renew.timer` | `10cce15c1e3a6ffd03e62400e8eda334aefbaa2cdc450a293aca0399a7413728` | Coincide |

Los blobs Git de las unidades también se verificaron contra la rama: servicio `5567c1772e5176463cc7bc355ec15b3f5dbd0ac7` y timer `3410b03052e165df7e4ef76513f8bb04f9fdfedb`. El script corresponde al blob `bd5bed161f1068830ddc6071625c2d76e67bc2a4`. Por tanto, queda corregida la observación anterior: **los archivos locales sí coinciden criptográficamente con los contenidos versionados**. La discrepancia de tamaños anotada en la inspección previa no invalida esta comparación por SHA-256 y debe considerarse una observación histórica, no evidencia de divergencia de contenido.

El script local pasó `bash -n` con código 0. Las unidades systemd aún no tienen validación satisfactoria: `systemd-analyze verify` se ejecutó antes de instalar el ejecutable y reportó que no existía `/usr/local/sbin/encit-certbot-renew.sh`. El calendario `*-*-* 03:17:00` sí fue reconocido por `systemd-analyze calendar`.

**Estado operativo:** los archivos sólo están materializados en el directorio de trabajo. No se han instalado en `/usr/local/sbin` ni en `/etc/systemd/system`; no se ha ejecutado el script y el timer permanece deshabilitado. La validación de las unidades deberá hacerse con el ejecutable disponible en una raíz temporal de prueba o tras una instalación expresamente autorizada, sin habilitar el timer.


### Resultado de validación temporal de unidades systemd (1-dic-2026)

Se intentó validar las unidades en una raíz temporal con un ejecutable sustituto en la ruta `ExecStart`, sin instalar ni ejecutar el script real. `systemd-analyze verify` no pudo completar la comprobación y reportó:

```text
encit-certbot-renew.service: Failed to create encit-certbot-renew.service/start: Unit sysinit.target not found.
encit-certbot-renew.timer: Failed to create encit-certbot-renew.timer/start: Unit sysinit.target not found.
```

La raíz temporal no incluía la unidad base `sysinit.target`, requerida por las dependencias implícitas de systemd. Por ello, el resultado es **inconcluso**: no demuestra un defecto en las unidades de renovación ni permite declararlas válidas. La sesión SSH se cerró al finalizar el intento; no se confirmó de forma independiente el estado del directorio temporal.

Para continuar, repetir la validación con una raíz temporal que incluya las unidades base mínimas necesarias (al menos `sysinit.target`) o validar contra el árbol de unidades del sistema, sin iniciar ni habilitar el timer. No usar el script real como ejecutable sustituto ni invocar el servicio durante esta validación.

**Aclaración de registros anteriores:** la tabla de hashes local/PR de la sección precedente prevalece sobre la frase anterior que indicaba que la coincidencia byte a byte seguía pendiente. La comparación SHA-256 de los tres artefactos sí se completó y los tres valores coincidieron exactamente.


### Validación satisfactoria de unidades systemd en raíz temporal (1-dic-2026)

Se repitió `systemd-analyze --root=<raíz-temporal> verify` incluyendo una unidad base `sysinit.target` y unidades auxiliares temporales para las dependencias `docker.service` y `network-online.target`. Para resolver `ExecStart` se proporcionó un ejecutable sustituto `/usr/bin/true` en la ruta esperada, sin copiar ni ejecutar el script real.

Resultado reportado por el administrador:

```text
========== VALIDACIÓN SYSTEMD ==========
Código systemd-analyze: 0
```

**Conclusión:** la sintaxis y la estructura de las unidades `encit-certbot-renew.service` y `encit-certbot-renew.timer` pasan la validación de `systemd-analyze verify` en esa raíz temporal, con las dependencias auxiliares descritas. Esto no equivale a una prueba de instalación en el árbol systemd real del host, ni valida la ejecución del script, el funcionamiento de Docker/Certbot, la renovación o la recarga de Nginx.

La sesión SSH se cerró con `logout` después de reportarse el código 0. No se reportaron errores adicionales. No se instalaron archivos en `/usr/local/sbin` o `/etc/systemd/system`, no se ejecutó el servicio y el timer no se habilitó.


### Instalación de script y unidades systemd en producción (1-dic-2026)

El administrador ejecutó la instalación de los tres archivos en el host `produccion`. Antes de instalar, los SHA-256 de los tres archivos fuente coincidieron con los valores de referencia documentados:

- Script `encit-certbot-renew.sh`: `4869b3a09616019e354d7165ebe807f44be5ffed9f348e01b7b2802db82bd54d`.
- Unidad `encit-certbot-renew.service`: `cb3ff930eb3bcf1e814c6a78b151ad8f17c5a1457da8997aee1ca0a9e040946b`.
- Unidad `encit-certbot-renew.timer`: `10cce15c1e3a6ffd03e62400e8eda334aefbaa2cdc450a293aca0399a7413728`.

No existían archivos previos en las rutas de destino. Se creó el directorio de respaldo vacío de archivos previos `/root/encit-systemd-backup-20261201-164316`, con modo 0700.

Rutas y permisos verificados:

| Destino | Propietario | Modo |
|---|---|---:|
| `/usr/local/sbin/encit-certbot-renew.sh` | `root:root` | `0750` |
| `/etc/systemd/system/encit-certbot-renew.service` | `root:root` | `0644` |
| `/etc/systemd/system/encit-certbot-renew.timer` | `root:root` | `0644` |

Después de la instalación se ejecutó `systemctl daemon-reload` y `systemd-analyze verify` sobre las dos unidades instaladas en sus rutas definitivas. Ambos comandos terminaron sin errores. `systemctl show` informó `LoadState=loaded` y las rutas esperadas para el servicio y el timer.

Estado posterior reportado:

- `encit-certbot-renew.service`: `inactive`.
- `encit-certbot-renew.timer`: `inactive`.
- `systemctl is-enabled encit-certbot-renew.timer`: `disabled`.

**Conclusión:** script y unidades instalados; propietarios y modos verificados; systemd recargado y unidades cargadas/validadas en el host real. El timer permanece deshabilitado y no se ha ejecutado el servicio. Por tanto, no se ha probado aún la ejecución operativa de la renovación ni la recarga de Nginx. No se realizaron cambios al certificado ni a los contenedores.


### Prueba controlada del servicio de renovación (1-dic-2026)

El administrador inició manualmente una sola ejecución mediante `systemctl start encit-certbot-renew.service`, sin habilitar el timer.

Resultado reportado:

- Código de `systemctl start`: `0`.
- Certbot procesó `/etc/letsencrypt/renewal/xitle.encit.unam.mx.conf` y respondió `Certificate not yet due for renewal`; el certificado vence el 2027-03-01 y no se intentó renovación.
- El script registró: `El certificado no cambió; no se requiere recarga de Nginx.`
- Systemd registró `Deactivated successfully` y `Finished`.
- Huella SHA-256 anterior y posterior idéntica: `A4:90:3E:D6:D4:E7:77:B1:4B:FF:47:84:00:AF:3E:71:42:AA:68:64:82:F5:B0:10:55:CD:95:10:E4:F7:C7:19`.
- Fechas del certificado antes y después sin cambio: `notBefore=Dec 1 18:39:14 2026 GMT`, `notAfter=Mar 1 18:39:13 2027 GMT`.
- Timer: `disabled` e `inactive`.

**Conclusión:** se validó en producción la ejecución de extremo a extremo del servicio para el caso en que Certbot determina que el certificado no está próximo a renovación. El script comparó la huella y omitió correctamente la recarga de Nginx. No hubo renovación real, cambio de certificado ni recarga. Tampoco se probó la rama de certificado cambiado (`nginx -t` y recarga graceful). El timer continúa deshabilitado.


### Activación del timer systemd en producción (1-dic-2026)

Tras la autorización expresa del administrador, se ejecutó:

```bash
systemctl enable --now encit-certbot-renew.timer
```

Resultado reportado:

- Se creó el enlace `/etc/systemd/system/timers.target.wants/encit-certbot-renew.timer` hacia la unidad instalada.
- `LoadState=loaded`.
- `ActiveState=active`; estado detallado `active (waiting)`.
- `UnitFileState=enabled`.
- Próxima ejecución mostrada por systemd: miércoles 2-dic-2026 a las 03:29:34 CST.
- Unidad activada por el timer: `encit-certbot-renew.service`.
- `LastTriggerUSec` vacío; no se había disparado todavía.
- El servicio `encit-certbot-renew.service` permanecía `inactive`, consistente con una unidad `oneshot` sin ejecución en curso.

**Conclusión:** timer habilitado y activo, esperando su próxima ejecución programada. El comando `enable --now` no ejecutó inmediatamente el servicio. La primera activación queda prevista para la hora indicada por `systemctl list-timers`; el horario incluye el retraso aleatorio configurado. La ejecución automática aún no ha sido observada.


### Diseño de supervisión local de renovación y HTTPS (1-dic-2026)

#### Evidencia de línea base

El administrador ejecutó comprobaciones de sólo lectura en `produccion` y reportó:

- Hora local `2026-12-01T16:49:47-06:00`, zona `America/Mexico_City`; reloj sincronizado y NTP activo.
- `encit-certbot-renew.timer`: `LoadState=loaded`, `ActiveState=active`, `UnitFileState=enabled`; próxima ejecución mostrada: 2-dic-2026 03:29:34 CST.
- `encit-certbot-renew.service`: `Result=success`, `ExecMainStatus=0`, `ActiveState=inactive`. El journal conserva la ejecución manual exitosa del 1-dic-2026, en la que Certbot no renovó porque el certificado no estaba en ventana.
- Certificado en disco: sujeto `CN=xitle.encit.unam.mx`, emisor Let's Encrypt YE2, `notAfter=Mar 1 2027 18:39:13 GMT`.
- HTTPS local con resolución de nombre hacia loopback: `HTTP=503 TLS_VERIFY=0`. El 503 es el comportamiento previsto mientras no exista upstream OJS en producción; la validación TLS fue satisfactoria.
- Contenedor `encit-production-platform-proxy-1`: `Up`, con TCP/80 y TCP/443 publicados en IPv4 e IPv6.
- No existían unidades `encit-certbot-monitor.*` instaladas; sólo estaban presentes las unidades de renovación.

#### Artefactos de supervisión preparados

Se añadieron a esta rama PR:

- `repos/infrastructure/production/scripts/encit-certbot-monitor.sh`: inspección de timer, resultado persistente de la última unidad de renovación, vigencia del certificado en disco, estado del contenedor proxy y respuesta HTTPS local con validación TLS.
- `repos/infrastructure/production/systemd/encit-certbot-monitor.service`: servicio `oneshot` como root, con timeout de dos minutos y dependencias de Docker/red.
- `repos/infrastructure/production/systemd/encit-certbot-monitor.timer`: ejecución diaria a las 05:30 hora local, aleatorización de hasta 10 minutos, precisión de un minuto y recuperación de ejecuciones perdidas.

La supervisión clasifica como crítico un certificado con 14 días o menos de vigencia y genera advertencia por debajo de 30 días. Comprueba que el timer de renovación esté activo y habilitado, que informe próxima ejecución y que el resultado persistente del servicio de renovación no sea `failed`. Comprueba también que el contenedor proxy esté ejecutándose y que HTTPS local complete TLS con `ssl_verify_result=0`.

Para la respuesta HTTP se aceptan los códigos 200 y 503: el 503 es actualmente esperado mientras OJS no esté desplegado en producción. Cualquier otro código se reporta como fallo. El script no fuerza renovaciones, no modifica unidades ni recarga/reinicia Nginx. Los resultados se escriben en stdout/stderr del servicio y, por tanto, en el journal de systemd.

#### Límites y estado

- Los artefactos están preparados en GitHub; todavía no se han materializado ni instalado en el host.
- No se ha ejecutado `bash -n`, `systemd-analyze verify` ni una ejecución controlada del monitor en producción.
- El timer de supervisión no está habilitado.
- No se ha configurado correo, webhook ni alerta externa; el journal es el único canal inicial de observación.
- La comprobación HTTPS es local al host y no sustituye una prueba externa de disponibilidad pública.
- Se valida el certificado presentado mediante la confianza TLS del sistema, pero no se compara su huella con el archivo de certificado en disco.
- La comprobación del servicio de renovación usa el resultado persistente de systemd; el journal debe revisarse para investigar contexto y mensajes de fallo.

**Conclusión:** queda preparado un diseño de supervisión local independiente de la renovación, con umbrales explícitos y sin acciones correctivas automáticas. Su instalación y activación requieren validación separada y autorización operativa. La automatización de renovación existente permanece habilitada y sin cambios.


### Instalación y prueba manual del monitor en producción (1-dic-2026)

Después de materializar los tres artefactos de supervisión en `/srv/encit/platform/production`, el administrador verificó que los contenidos coincidían byte por byte con los archivos de la rama PR mediante `git hash-object`:

| Archivo fuente | Git blob SHA |
|---|---|
| `scripts/encit-certbot-monitor.sh` | `98f6ba3df21f81c9d04717e7c7b28e2108aa8ed4` |
| `systemd/encit-certbot-monitor.service` | `303922ac9069fd081c6cfc328dea8054bfd630c7` |
| `systemd/encit-certbot-monitor.timer` | `f9234d3a03fc26fc212767fbfced7889bb7a8a16` |

El script pasó `bash -n` con código 0. La primera validación de `systemd-analyze verify` devolvió código 1 porque el ejecutable indicado por `ExecStart` aún no existía en su ruta definitiva; el calendario `*-*-* 05:30:00` fue reconocido y su siguiente elapse reportado fue el 2-dic-2026 a las 05:30 CST.

Tras autorización expresa, se instalaron los archivos en producción:

| Destino | Propietario | Modo | Tamaño |
|---|---|---:|---:|
| `/usr/local/sbin/encit-certbot-monitor.sh` | `root:root` | `0750` | 3826 bytes |
| `/etc/systemd/system/encit-certbot-monitor.service` | `root:root` | `0644` | 305 bytes |
| `/etc/systemd/system/encit-certbot-monitor.timer` | `root:root` | `0644` | 228 bytes |

Se ejecutó `systemctl daemon-reload`. La validación de las unidades instaladas en sus rutas definitivas con `systemd-analyze verify` terminó con código 0. En ese momento el timer de monitoreo permanecía `disabled` e `inactive`.

#### Ejecución manual controlada

Con autorización expresa, el administrador ejecutó una sola vez `systemctl start encit-certbot-monitor.service`. Resultado reportado:

- `systemctl start`: código 0.
- Systemd: `Result=success`, `ExecMainCode=0`, `ExecMainStatus=0`, `ActiveState=inactive` al finalizar, consistente con un servicio `oneshot`.
- El timer de renovación fue detectado habilitado y activo, con próxima ejecución reportada para el 2-dic-2026 a las 03:38:17 CST.
- El resultado persistente de `encit-certbot-renew.service` fue `success`.
- El certificado en disco tenía más de 30 días de vigencia; expiración reportada: 1-mar-2027 18:39:13 GMT.
- El contenedor proxy fue detectado en ejecución.
- La comprobación HTTPS local terminó con `HTTP 503` y `ssl_verify_result=0`: la cadena TLS se validó correctamente y el 503 es el comportamiento previsto mientras OJS no esté desplegado en producción.
- El journal terminó con `Supervisión finalizada sin fallos críticos` y systemd registró `Deactivated successfully`.

Estado posterior reportado:

- `encit-certbot-monitor.timer`: `disabled`, `inactive`.
- `encit-certbot-renew.timer`: `enabled`, `active`.

**Conclusión:** el script y las unidades del monitor están instalados y las unidades pasaron la validación systemd en el host real. La ejecución manual verificó satisfactoriamente las comprobaciones locales de renovación, vigencia del certificado, proxy y HTTPS/TLS. No se realizó renovación, recarga ni reinicio de Nginx. El timer de monitoreo no se habilitó; su calendario está preparado, pero no existe todavía supervisión periódica automática. La renovación automática existente permanece habilitada y activa, sin cambios.

**Límites:** la comprobación HTTPS del monitor es local al host y no sustituye una prueba de disponibilidad pública. La respuesta 503 no representa un fallo TLS; indica que el upstream OJS aún no está desplegado en producción. No se ha configurado alerta externa: el journal continúa siendo el canal de registro.


### Activación del timer de supervisión en producción (1-dic-2026)

Tras autorización expresa del administrador, se habilitó e inició el timer de supervisión mediante:

```bash
systemctl enable --now encit-certbot-monitor.timer
```

Resultado reportado por el administrador:

- Código de salida: `0`.
- Systemd creó el enlace `/etc/systemd/system/timers.target.wants/encit-certbot-monitor.timer` hacia la unidad instalada.
- `encit-certbot-monitor.timer`: `LoadState=loaded`, `ActiveState=active`, `UnitFileState=enabled`.
- Próxima ejecución mostrada por `systemctl list-timers`: miércoles 2-dic-2026 a las 05:33:40 CST.
- `LastTriggerUSec` vacío: el timer aún no había disparado el servicio al momento de la comprobación.
- `encit-certbot-renew.timer` permaneció `enabled` y `active`; no se modificó su programación.

**Conclusión:** la supervisión local de renovación y HTTPS quedó habilitada para ejecución periódica diaria. La primera ejecución está programada para el 2-dic-2026 a las 05:33:40 CST, según la salida de systemd, que incorpora el retraso aleatorio configurado. La activación del timer no había producido todavía una ejecución del servicio: no se reportó `LastTriggerUSec`. La ejecución manual satisfactoria descrita en la sección anterior es la única prueba operativa del monitor hasta este momento.

**Estado vigente:** tanto `encit-certbot-monitor.timer` como `encit-certbot-renew.timer` están habilitados y activos. El monitor no renueva certificados ni recarga/reinicia Nginx; sólo realiza las comprobaciones locales descritas anteriormente y registra el resultado en el journal. No se ha configurado un canal de alerta externo. Las afirmaciones históricas de las secciones anteriores que indicaban que el timer de monitoreo estaba deshabilitado corresponden al estado previo a esta activación y quedan superadas por este registro.
