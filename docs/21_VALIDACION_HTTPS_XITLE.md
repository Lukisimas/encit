# Validación del despliegue HTTPS de Xitle en producción

**Fecha:** 1 de diciembre de 2026  
**Host:** `produccion` (`10.129.101.2`)  
**FQDN:** `xitle.encit.unam.mx`  
**IP pública:** `132.247.168.166`  
**Proxy:** Nginx `1.30.4`, imagen fijada por digest `sha256:d5792f71a9496b833bc08ea834a758c46e2b6a6306c10f4be926f38a656cdc1c`.

## Aplicación de la configuración

Después de la emisión real del certificado Let's Encrypt mediante HTTP-01 webroot, el administrador aplicó en `/srv/encit/platform/production` la configuración HTTPS previamente preparada:

- Compose publica TCP/80 y TCP/443.
- El proxy monta `./letsencrypt` en `/etc/letsencrypt` como sólo lectura.
- El vhost conserva la ruta `/.well-known/acme-challenge/` por HTTP, redirige el resto de HTTP a HTTPS y configura TLS 1.2/1.3.
- HTTPS devolvía temporalmente HTTP 503 con `Cache-Control: no-store`, inicialmente porque OJS aún no estaba desplegado.
- Se crearon respaldos de los dos archivos de configuración anteriores con sufijo `20261201-141206`.

Antes de recrear el servicio se comprobó que `fullchain.pem` y `privkey.pem` existían y no estaban vacíos. `docker compose config --quiet` terminó correctamente. La validación de Nginx se ejecutó en un contenedor efímero, aislado con `--network none`, y devolvió `syntax is ok` y `test is successful`.

El administrador autorizó preparar HTTPS y habilitar TCP/443. Se ejecutó exclusivamente:

```bash
sudo docker compose up -d --no-deps --pull never proxy
```

Docker informó que `encit-production-platform-proxy-1` inició correctamente.

## Validación local en producción

La inspección posterior reportó:

- Contenedor `encit-production-platform-proxy-1`: `Up`.
- Publicaciones Docker: `0.0.0.0:80->80/tcp`, `[::]:80->80/tcp`, `0.0.0.0:443->443/tcp` y `[::]:443->443/tcp`.
- El host presenta listeners `docker-proxy` en IPv4 e IPv6 para TCP/80 y TCP/443.
- `docker exec encit-production-platform-proxy-1 nginx -t`: sintaxis correcta y prueba exitosa.
- Petición HTTP local con resolución forzada a loopback: `HTTP=301`, destino `https://xitle.encit.unam.mx/`.
- Petición HTTPS local con resolución forzada a loopback: `HTTP=503`, `TLS_VERIFY=0`, IP remota `127.0.0.1`.
- `openssl s_client` presentó `CN=xitle.encit.unam.mx`, emisor Let's Encrypt `YE2`, `Verification: OK` y `Verify return code: 0 (ok)`.

## Validación desde estación externa

Desde la estación externa del administrador, origen `10.17.82.52`, se reportó:

- `Resolve-DnsName xitle.encit.unam.mx -Type A -Server 8.8.8.8`: A `132.247.168.166`, TTL 7200.
- `Test-NetConnection xitle.encit.unam.mx -Port 443`: destino `132.247.168.166:443`, `TcpTestSucceeded: True`.
- `curl.exe -sS -D - -o NUL http://xitle.encit.unam.mx/`: `HTTP/1.1 301 Moved Permanently`, `Location: https://xitle.encit.unam.mx/`.
- `curl.exe -sS -D - -o NUL https://xitle.encit.unam.mx/`: `HTTP/1.1 503 Service Temporarily Unavailable`, `Cache-Control: no-store`.
- `curl.exe -sS -o NUL -w "HTTP=%{http_code} TLS_VERIFY=%{ssl_verify_result}" https://xitle.encit.unam.mx/`: `HTTP=503 TLS_VERIFY=0`.

## Conclusión

Quedan validados el DNS A público, la llegada externa de TCP/443, la redirección HTTP→HTTPS y la presentación del certificado público con cadena de confianza aceptada por el cliente externo. El estado HTTP 503 fue inicialmente intencional, mientras el sitio de aplicación no estaba disponible.

La publicación de listeners Docker en `[::]` no demuestra conectividad IPv6 pública; esta no se probó.

## Alcance y pendientes

- En la etapa inicial se inició exclusivamente el proxy. No se iniciaron OJS ni MariaDB.
- No se modificaron DNS, OPNsense, NAT ni reglas de firewall durante esa etapa.
- La ruta HTTP-01 webroot y la emisión real del certificado están documentadas en `docs/14_CERTBOT_XITLE_BOOTSTRAP.md`.
- No se ha ejecutado `certbot renew --dry-run` ni se ha instalado automatización de renovación/recarga de Nginx.

## Diagnóstico del 503 después del inicio de OJS web (3-dic-2026)

Tras iniciar exclusivamente el servicio `web` de OJS en PROD, el administrador reportó que la URL pública continuó respondiendo `503 Service Temporarily Unavailable`.

Comprobaciones de sólo lectura realizadas desde el host de producción:

- Logs de `encit-revista-prod-web-1`: Apache 2.4.71/PHP 8.3.37 inició y quedó en primer plano.
- Estado del contenedor web: `running`, código de salida 0; no tiene healthcheck configurado.
- Solicitud HTTP desde el propio contenedor OJS a `http://127.0.0.1/`: `302 Found`, con cuerpo recibido.
- Resolución del hostname Docker `revista-prod-web` desde el contenedor proxy: `172.18.0.3`.
- Solicitud HTTP desde el proxy directamente a `http://revista-prod-web/`: `302`.
- Solicitud HTTP al propio proxy por loopback con `Host: xitle.encit.unam.mx`: `301`.
- Solicitud HTTPS al propio proxy por loopback para `xitle.encit.unam.mx`: `503`.

La inspección de la configuración efectiva mediante `nginx -T` identificó la causa directa:

- El bloque TLS para `server_name xitle.encit.unam.mx` contiene `location /` con `return 503;` (línea 184 de la salida inspeccionada).
- El comentario de ese bloque aún dice que OJS no está desplegado, aunque el servicio `web` ya fue iniciado.
- El bloque HTTP sólo redirige a HTTPS; por ello el acceso público termina en el bloque TLS que devuelve el 503 explícitamente.

## Conclusión y alcance del diagnóstico

La resolución Docker y la conectividad HTTP básica entre proxy y OJS funcionan. El 503 no es un error de conexión al upstream: es una respuesta estática configurada explícitamente en el bloque HTTPS de Xitle. La causa quedó identificada, pero todavía no se ha modificado el vhost ni se ha recargado Nginx.

No se modificaron configuraciones, redes, DNS, firewall ni servicios durante este diagnóstico. No se iniciaron `worker` ni `scheduler`; tampoco se ejecutó el instalador OJS ni se creó una cuenta administradora.
