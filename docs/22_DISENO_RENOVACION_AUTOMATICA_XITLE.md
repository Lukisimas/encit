# Diseño de renovación automática y recarga controlada de Nginx para Xitle

**Fecha del diseño:** 1 de diciembre de 2026  
**Host objetivo:** `produccion`  
**Nombre:** `xitle.encit.unam.mx`  
**Método ACME:** Let's Encrypt HTTP-01 con webroot  
**Directorio de trabajo:** `/srv/encit/platform/production`

## 1. Estado y alcance

El certificado público fue emitido mediante HTTP-01 webroot y se validó desde una estación externa. El proxy Nginx ya publica TCP/80 y TCP/443, redirige HTTP a HTTPS y presenta el certificado con cadena de confianza válida.

Este documento define el diseño de renovación automática y recarga controlada. **No instala scripts ni unidades systemd, no ejecuta `renew --dry-run`, no habilita temporizadores y no modifica el host.** La activación queda pendiente de validar el procedimiento y autorizar su instalación.

## 2. Decisión de arquitectura

Se propone usar un servicio `systemd` de tipo `oneshot` y un timer diario en el host, ejecutando Certbot en un contenedor efímero. No se instalará Certbot como paquete del host.

Flujo:

1. El timer inicia el servicio como root.
2. Un script de host adquiere un bloqueo con `flock` para impedir ejecuciones simultáneas.
3. El script obtiene la huella SHA-256 del certificado vigente.
4. Ejecuta `certbot renew --non-interactive` en un contenedor con imagen fijada por digest, montando el estado persistente y el webroot.
5. Compara la huella del certificado después de la ejecución.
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
- Verificar que Docker, Docker Compose, OpenSSL y `flock` estén disponibles.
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

## 8. Pruebas previas obligatorias

Antes de instalar o habilitar el timer:

1. Ejecutar manualmente Certbot con `renew --dry-run --non-interactive`, usando la misma imagen fijada, estado y webroot. Confirmar que el challenge de staging se completa sin detener Nginx.
2. Confirmar que la huella del certificado de producción no cambia durante el dry-run.
3. Confirmar que el proxy sigue `Up`, TCP/80 y TCP/443 siguen publicados y HTTPS mantiene `TLS_VERIFY=0`.
4. Revisar el script y las unidades en el host antes de instalarlos.
5. Ejecutar el script una vez manualmente cuando se haya instalado; si el certificado no está dentro de la ventana de renovación, debe registrar que no hubo renovación y no recargar Nginx.
6. Probar por separado `nginx -t` y una recarga controlada sólo cuando se autorice esa prueba.
7. Comprobar los registros del servicio y del timer con `systemctl status`, `systemctl list-timers` y `journalctl -u encit-certbot-renew.service`.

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

Una vez aprobado el diseño y superado el dry-run, se podrán materializar el script y las unidades en el host, inicialmente sin habilitar el timer. Después de una ejecución manual satisfactoria y revisión de logs, se habilitará el timer mediante autorización operativa específica.

La implementación debe documentarse en la rama PR antes de afirmar que existe automatización. La habilitación del timer y la prueba de recarga deben registrarse con sus salidas reales. No ejecutar `systemctl enable --now`, no crear archivos bajo `/etc/systemd/system` y no instalar el script durante esta fase de diseño.

## 11. Estado

- Certificado Let's Encrypt emitido y validado externamente.
- HTTP-01 webroot público validado.
- Nginx HTTPS activo y validado externamente.
- Imagen Certbot disponible localmente y fijada por digest.
- `certbot renew --dry-run`: pendiente.
- Script de renovación/recarga: diseñado, no instalado.
- Servicio y timer systemd: diseñados, no instalados ni habilitados.
- Recarga controlada posterior a una renovación: pendiente de prueba.
- Monitoreo/alerta institucional: pendiente de definir.
