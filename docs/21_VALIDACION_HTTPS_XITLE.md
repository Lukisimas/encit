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

## Corrección del vhost HTTPS y verificación posterior (3-dic-2026)

Con autorización expresa del administrador se modificó únicamente el archivo persistente:

`/srv/encit/platform/production/proxy/conf.d/xitle.encit.unam.mx.conf`

- Se creó el respaldo `xitle.encit.unam.mx.conf.bak-20261203-124659`.
- En el `location /` del vhost HTTPS se sustituyó la respuesta estática `return 503;` por `proxy_pass http://revista-prod-web:80;`.
- Se configuró HTTP/1.1 y se reenviaron `Host`, `X-Real-IP`, `X-Forwarded-For` y `X-Forwarded-Proto`.
- Se incluyeron en el contexto `location` los encabezados de seguridad y HSTS para conservarlos al definir encabezados locales.
- Se retiró `Cache-Control: no-store`, que pertenecía al estado provisional.
- `nginx -t` devolvió `syntax is ok` y `test is successful`.
- Se ejecutó `nginx -s reload` dentro del contenedor proxy; Nginx confirmó `signal process started`. No se recreó el contenedor.

La comprobación inmediata posterior a la recarga dio HTTP 301 para HTTP y HTTP 503 para HTTPS. Sin embargo, una segunda inspección de las cabeceras HTTP demostró que el resultado HTTPS efectivo ya era `302 Found`, no 503:

- HTTPS por loopback a través de Nginx: `302 Found`, `X-Powered-By: PHP/8.3.37`, destino `https://xitle.encit.unam.mx/index.php/index/en/install`.
- Solicitud directa al upstream desde el proxy, con `Host: xitle.encit.unam.mx` y `X-Forwarded-Proto: https`: `302 Found` al mismo destino.
- La respuesta HTTPS por Nginx incluyó `X-Content-Type-Options`, `Referrer-Policy`, `X-Frame-Options`, `Permissions-Policy` y `Strict-Transport-Security`.
- El único registro 503 encontrado en los logs recientes del proxy corresponde a la petición anterior a la recarga, a las 18:47:45 UTC.

**Conclusión actual:** la configuración corregida está cargada y el proxy HTTPS alcanza OJS, que responde con la redirección esperada hacia el instalador. El 503 observado inmediatamente después de la recarga fue transitorio o correspondió a la petición anterior a que la nueva configuración quedara efectiva; no se ha observado un 503 en la comprobación posterior con cabeceras completas.

La instalación OJS aún no se ha ejecutado ni se ha creado una cuenta administradora. No se iniciaron `worker` ni `scheduler`; no se modificaron DNS, firewall ni OPNsense.


## Confirmación de acceso a la página de instalación en PROD (3-dic-2026)

El administrador confirmó que el navegador ya muestra la página de instalación de OJS en:

`https://xitle.encit.unam.mx/index.php/index/es/install`

Esto confirma el acceso funcional al instalador a través del dominio público y HTTPS, después de corregir el vhost del proxy. La confirmación es de accesibilidad de la página; no acredita que el asistente de instalación se haya completado.

Estado al momento de esta confirmación:

- OJS web y MariaDB iniciados; MariaDB había sido reportada saludable.
- Página del instalador accesible en español mediante HTTPS.
- Instalación OJS aún pendiente; no se ha confirmado creación de la cuenta administradora.
- Los servicios `worker` y `scheduler` permanecen sin iniciar.


## Revisión de parámetros de configuración antes de la instalación (3-dic-2026)

Se revisó la salida filtrada de `config.inc.php` proporcionada por el administrador, sin exponer contraseñas ni claves. Los valores observados incluyen:

- URL base: `https://xitle.encit.unam.mx`; zona horaria: `America/Mexico_City`.
- Base de datos: driver `mysqli`, host `db`, base y usuario `ojs`.
- Archivos: `/var/ojs-files` para el directorio privado y `public` para los archivos públicos.
- HTTPS obligatorio; SMTP habilitado con `smtp.gmail.com:587` y autenticación TLS.
- `installed = Off` y `sandbox = Off`.

**Punto pendiente:** la directiva `[i18n] locale = en` todavía indica inglés, aunque el administrador accede al instalador mediante la ruta con segmento `/es/`. Antes de instalar debe seleccionarse español como idioma principal en el asistente, si está disponible, y confirmarse que la selección se conserve. No se modificó `config.inc.php`, no se ejecutó el instalador y no se crearon credenciales administrativas. La contraseña de base de datos y las credenciales SMTP no se mostraron ni documentaron.


## Revisión de campos del instalador OJS en PROD (3-dic-2026)

El administrador revisó las secciones de configuración de archivos, base de datos, OAI y Beacon. Se confirmaron los valores previstos para los campos de almacenamiento y conexión: directorio privado `/var/ojs-files`, driver MySQLi/MariaDB, servidor `db`, usuario `ojs` y base `ojs`; la contraseña se toma del entorno PROD y no se compartió.

El instalador informó que PHP permite cargas de archivos con un máximo de `64M`. El administrador indicó que ese límite no se puede modificar desde el formulario. También confirmó que ya configuró la sección de cuenta administradora. No se recibieron ni documentaron la contraseña ni otros datos sensibles de esa cuenta.

Esta revisión no implica que se haya enviado el formulario: la instalación sigue pendiente de autorización explícita. No se ha confirmado la inicialización del esquema de OJS ni el alta de la cuenta administradora.


## Diagnóstico de autenticación MariaDB durante la instalación inicial (3-dic-2026)

Al enviar el formulario de instalación, OJS informó un error al establecer la zona horaria de la conexión SQL: MariaDB rechazó al usuario `ojs` desde la dirección del contenedor web `172.19.0.3` (SQLSTATE `HY000`, error `1045`). El mensaje corresponde a la consulta `SET time_zone = '-06:00'`; no demuestra un problema con la zona horaria en sí, sino un fallo previo de autenticación.

El administrador confirmó que volvió a introducir el valor de `MARIADB_PASSWORD` del archivo `/srv/encit/apps/revista/prod/.env` y obtuvo el mismo rechazo.

Como prueba de sólo lectura, ejecutó dentro del servicio MariaDB:

```sql
SELECT CURRENT_USER(), DATABASE();
```

usando TCP a `127.0.0.1`, usuario `ojs` y la contraseña tomada de `MARIADB_PASSWORD`. MariaDB devolvió:

- `CURRENT_USER() = ojs@%`
- `DATABASE() = ojs`

**Conclusión acotada:** la contraseña de `MARIADB_PASSWORD` permite autenticar al usuario `ojs` desde el propio contenedor MariaDB y seleccionar la base `ojs`. Esto no valida todavía la misma autenticación desde el contenedor web ni confirma que la contraseña almacenada en `config.inc.php` coincida con el valor efectivo del entorno.

No se modificaron contraseñas, usuarios, permisos, datos ni servicios. La instalación no se ha completado; no se debe volver a enviar el formulario hasta comparar de forma segura la configuración de conexión que OJS utiliza con el valor del entorno y probar la autenticación desde el contenedor web sin revelar secretos. Los servicios `worker` y `scheduler` permanecen detenidos.


## Validación de conexión desde OJS y estado del esquema tras el error (3-dic-2026)

El administrador ejecutó una prueba de sólo lectura desde el contenedor `web`, usando los parámetros de `/var/www/html/config.inc.php` y PHP `mysqli`. La conexión a `db` y la base `ojs` fue exitosa; `SELECT CURRENT_USER()` devolvió `ojs@%`.

También consultó `information_schema.tables` desde MariaDB, filtrando por la base actual `ojs`. El resultado fue `0` tablas; las comprobaciones de las tablas `versions`, `journals` y `users` devolvieron `NULL` porque no existe ninguna tabla.

**Conclusión:** la credencial almacenada en la configuración de OJS autentica correctamente desde el contenedor web, y la base de datos sigue vacía. El intento fallido del instalador no creó el esquema ni dejó tablas parciales. La causa del rechazo observado durante el envío del formulario sigue sin identificarse; la prueba directa con `mysqli` no reproduce todavía el mismo flujo de conexión del instalador.

No se modificaron credenciales, permisos, datos ni servicios. No se debe reenviar el formulario hasta aislar la diferencia entre la conexión directa de PHP y la conexión iniciada por el instalador. Los servicios `worker` y `scheduler` permanecen detenidos.


## Reproducción de la operación SQL que falló en el instalador (3-dic-2026)

El administrador ejecutó desde el contenedor `web` una prueba PHP `mysqli` con los parámetros leídos de `/var/www/html/config.inc.php`. Tras conectar a la base `ojs`, ejecutó exactamente:

```sql
SET time_zone = '-06:00';
```

La operación terminó correctamente y el comando reportó: `OK: conexión y SET time_zone exitosos`.

**Conclusión:** la conexión PHP directa desde el contenedor web autentica correctamente y puede ejecutar la misma sentencia de zona horaria indicada en el error del instalador. Junto con la consulta previa a `information_schema.tables`, que mostró cero tablas, la evidencia indica que el fallo original no se reproduce fuera del flujo de instalación y que el esquema continúa sin inicializarse. La causa del error original permanece pendiente de aislar; no debe atribuirse a la contraseña ni a la zona horaria sin evidencia adicional.

No se modificaron datos, credenciales, permisos ni servicios. No se reenvió el formulario. Los servicios `worker` y `scheduler` permanecen detenidos.


## Prueba PDO desde el contenedor web con parámetros de config.inc.php (3-dic-2026)

Para aislar la diferencia entre la conexión directa de PHP y el flujo del instalador, el administrador ejecutó una prueba de sólo lectura desde el contenedor `web`, creando una conexión PDO con los parámetros `host`, `name`, `username` y `password` leídos de `/var/www/html/config.inc.php`. La prueba ejecutó además la sentencia:

```sql
SET time_zone = '-06:00';
```

El resultado fue: `OK: PDO conectado y SET time_zone exitoso`.

**Conclusión:** también funciona PDO desde el contenedor web con las credenciales almacenadas en `config.inc.php`, y la sentencia exacta que aparece en el error del instalador se ejecuta correctamente fuera del envío del formulario. Sumado a las pruebas previas con MariaDB y `mysqli`, no hay evidencia de un fallo general de autenticación, permisos, conectividad o zona horaria. La diferencia pendiente de aislar está en el flujo de instalación y/o en los valores efectivos que éste utiliza al procesar el formulario. No se atribuye todavía una causa concreta.

No se modificaron credenciales, permisos, datos ni servicios. No se reenvió el formulario y no se creó el esquema OJS. Los servicios `worker` y `scheduler` permanecen detenidos.

## Localización del autoloader PKP para inspeccionar la conexión Laravel (3-dic-2026)

Al intentar iniciar un diagnóstico de la conexión configurada en Laravel, el comando inicial falló porque no existe `/var/www/html/vendor/autoload.php`. La búsqueda de sólo lectura dentro del contenedor `web` encontró estos autoloaders:

- `/var/www/html/lib/pkp/lib/vendor/autoload.php`
- `/var/www/html/plugins/paymethod/paypal/vendor/autoload.php`

La búsqueda limitada de `config/database.php` bajo `/var/www/html` no devolvió rutas. En una prueba PHP posterior, el administrador confirmó que la clase `Illuminate\\Support\\Facades\\DB` está disponible (`Laravel DB facade disponible=yes`). La salida compartida no mostró una ruta de `bootstrap/app.php`.

**Conclusión:** se localizó el autoloader de PKP y se confirmó que la fachada DB de Laravel está disponible, pero todavía no se ha inicializado el contenedor de la aplicación ni inspeccionado la conexión efectiva usada por `DB::connection()`. Por tanto, la causa del error de autenticación durante el envío del instalador sigue sin determinarse.

Las pruebas fueron de sólo lectura. No se modificaron archivos, credenciales, permisos, datos ni servicios; no se reenvió el formulario y no se creó el esquema OJS. Los servicios `worker` y `scheduler` permanecen detenidos.

## Validación de la conexión Laravel con el bootstrap real de OJS (3-dic-2026)

Se ejecutó una prueba PHP de sólo lectura dentro del contenedor `web`, inicializando el entorno mediante el archivo real `/var/www/html/lib/pkp/includes/bootstrap.php` (con `INDEX_FILE_LOCATION` definido como lo hace `index.php`). La prueba no llamó a `Application::execute()` ni al instalador.

Laravel reportó:

- Conexión predeterminada: `mysql`.
- Driver: `mysql`; clase resuelta: `Illuminate\\Database\\MySqlConnection`.
- Host: `db`; base: `ojs`; usuario: `ojs`.
- Contraseña presente en la configuración efectiva (su valor no se imprimió).
- Consulta `SELECT CURRENT_USER(), DATABASE()`: correcta; MariaDB devolvió `ojs@%` y base `ojs`.

**Conclusión:** el bootstrap real de OJS configura Laravel con los parámetros esperados y la conexión Laravel autentica correctamente desde el contenedor web. Esto descarta, para esta ejecución de diagnóstico, que Laravel esté usando un host, usuario, base o contraseña ausentes/distintos, y confirma que el fallo anterior no se reproduce al inicializar el bootstrap y consultar la base. La causa del rechazo registrado durante el POST del instalador sigue pendiente; todavía no se ha reproducido el contexto exacto de esa petición.

No se imprimieron secretos ni se modificaron archivos, credenciales, permisos, datos o servicios. No se reenvió el formulario ni se creó el esquema OJS. Los servicios `worker` y `scheduler` permanecen detenidos.

## Ejecución de SET time_zone mediante Laravel DB::statement (3-dic-2026)

Con el bootstrap real de OJS inicializado dentro del contenedor `web`, se ejecutó la sentencia usada por el instalador a través de `Illuminate\\Support\\Facades\\DB::statement()`:

```sql
SET time_zone = '-06:00'
```

Resultado: `Laravel DB::statement SET time_zone=OK`.

La operación se realizó en una sesión SQL de diagnóstico y no envió el formulario de instalación ni modificó el esquema OJS. Junto con la consulta anterior mediante la conexión Laravel, confirma que el bootstrap y la conexión efectiva ejecutan correctamente esta sentencia en una prueba independiente. El error de autenticación registrado durante las peticiones POST del instalador no se ha reproducido; su causa permanece pendiente de identificar. No se modificaron archivos, credenciales, datos ni servicios.

## Inspección del cargador de configuración y zona horaria del instalador (3-dic-2026)

Se inspeccionó código fuente de sólo lectura dentro del contenedor `web`:

- `PKPContainer::loadConfiguration()` construye `database.default` y `database.connections[driver]` a partir de `Config::getVar('database', ...)`, incluyendo host, nombre, usuario, puerto, socket y contraseña. No se localizó un `config/database.php` en la inspección anterior.
- `PKPApplication::__construct()` inicializa el contenedor Laravel; `initializeLaravelContainer()` invoca la carga de configuración.
- `PKPInstall::initializeDatabaseTimeZone()` calcula el offset de PHP, identifica la clase de conexión y ejecuta `DB::statement()`; el bloque captura `Exception` y convierte el fallo en el error de instalación mostrado.

La inspección confirma que la conexión Laravel depende de los valores leídos por PKP desde `config.inc.php`. La prueba aislada ya validó la conexión y `SET time_zone` usando el bootstrap real. Todavía falta contrastar la carga de configuración y el ciclo de ejecución de una petición HTTP del instalador para explicar por qué los POST anteriores registraron un error de autenticación que no se reproduce en las pruebas independientes.

No se modificaron archivos, configuración, credenciales, datos ni servicios; no se envió otra petición POST al instalador.


## Detalle del ciclo HTTP del instalador y carga de configuración (3-dic-2026)

Se amplió la inspección de sólo lectura del código fuente de OJS/PKP a partir de la salida compartida:

- **PKPContainer::loadConfiguration()** (líneas 359–387) obtiene el driver con getDatabaseDriverName() y construye database.default y database.connections[$driver] con valores de Config::getVar('database', ...). Incluye host, base, usuario, puerto, socket y contraseña.
- **PKPApplication::__construct()** llama a initializeLaravelContainer(). Este método registra PKPContainer y proveedores, carga configuración y llama a initializeTimeZone().
- **PKPApplication::initializeTimeZone()** sincroniza la zona horaria de la base sólo cuando Application::isInstalled() devuelve verdadero. Como la instalación aún no está completada, esa ruta no ejecuta la sentencia durante el bootstrap inicial.
- **PKPApplication::execute()** delega la petición al dispatcher (dispatch($this->getRequest())); el código inspeccionado no muestra una modificación de credenciales en ese método.
- **PKPInstall::initializeDatabaseTimeZone()** se ejecuta dentro del flujo de instalación, calcula el offset de la zona elegida en el formulario, determina el tipo de conexión y llama a DB::statement(). Su catch (Exception) convierte cualquier excepción en el mensaje Failed to set database timezone.

**Conclusión acotada:** la configuración Laravel construida por PKP procede de config.inc.php; el bootstrap y la sentencia aislada ya fueron probados con éxito. El código inspeccionado no aporta evidencia de que execute() altere las credenciales. La diferencia que origina el error observado en los POST no queda explicada por estas lecturas; hace falta instrumentar o inspeccionar el estado de la conexión en el contexto exacto de la petición de instalación antes de atribuir una causa.

No se envió otra petición HTTP, no se modificaron archivos del servidor, credenciales, datos ni servicios. worker y scheduler siguen sin autorización de arranque.


## Hallazgo: el preInstall sustituye la configuración Laravel de base de datos (3-dic-2026)

La búsqueda de referencias a `initializeDatabaseTimeZone()` y de operaciones de conexión devolvió:

- `PKPInstall::preInstall()` registra `Illuminate\\Database\\DatabaseServiceProvider`, ejecuta `parent::preInstall()` y, si el parámetro `timeZone` está presente, llama a `initializeDatabaseTimeZone()`.
- Antes de `parent::preInstall()`, la línea 103 de `PKPInstall.php` ejecuta `FacadesConfig::set('database', $config)`.
- En el ámbito inspeccionado, no aparecieron llamadas explícitas a `DB::purge()`, `disconnect()`, `reconnect()` ni `setDefaultConnection()`. La única coincidencia de configuración dinámica fue `FacadesConfig::set('database', $config)` en `PKPInstall.php`.

**Implicación para el diagnóstico:** se identificó un punto concreto que puede explicar la diferencia entre el bootstrap aislado y el POST: el flujo de instalación reemplaza la configuración Laravel `database` antes de ejecutar la sentencia de zona horaria. Aún no se conoce el contenido de `$config` ni su procedencia; por tanto, no se concluye que contenga credenciales incorrectas. El siguiente análisis debe inspeccionar cómo se construye `$config` y qué hace `parent::preInstall()`.

La inspección fue de sólo lectura. No se volvió a enviar el formulario, no se modificaron archivos, configuración, credenciales, datos ni servicios.


## Inspección de `Installer::preInstall()` y parámetros del formulario (3-dic-2026)

La salida de lectura de `lib/pkp/classes/install/Installer.php` (líneas 160–184) muestra que `parent::preInstall()` registra el evento, recupera la versión actual si no está definida, prepara el locale y los locales instalados, inicializa `DBDataXMLParser` y ejecuta el hook `Installer::preInstall`. En el cuerpo inspeccionado no modifica los parámetros de conexión.

La búsqueda localiza `Installer::getParam()` en `Installer.php:565`; `PKPInstall::preInstall()` usa los parámetros `databaseDriver`, `databaseHost`, `databasePort`, `unixSocket`, `databaseName`, `databaseUsername` y `databasePassword` para reemplazar la conexión Laravel antes de llamar al método padre. La búsqueda también muestra que el mismo conjunto de datos se utiliza más adelante al escribir la configuración de OJS.

**Estado del diagnóstico:** el origen inmediato de la conexión de zona horaria sigue siendo el valor retornado por `getParam('databasePassword')` en el POST. La salida actual no demuestra si ese valor llega alterado, vacío o con algún problema de interpretación, ni qué ejecuta el hook registrado. El siguiente paso es inspeccionar `getParam()` y localizar el punto en que el instalador carga los parámetros de la petición y los hooks pertinentes.

Inspección de sólo lectura; no se reenvió el formulario ni se modificaron archivos, credenciales, datos o servicios.


## Inspección de almacenamiento de parámetros del instalador (3-dic-2026)

La salida de `Installer.php` confirma que `getParam($name)` devuelve únicamente `$this->params[$name] ?? null` (líneas 565–568); no lee directamente la petición HTTP. La búsqueda localiza en `InstallForm.php` un valor inicial vacío para `databasePassword` (línea 151) y su inclusión en la lista de parámetros del formulario (línea 175). En el código localizado no apareció una asignación `setParam` ni otra escritura de parámetros en los directorios inspeccionados.

**Hipótesis pendiente:** hay que verificar cómo `InstallForm` procesa los datos POST y cómo el controlador/objeto instalador construye `$this->params`. El valor predeterminado vacío no demuestra por sí solo que el POST lo haya sobrescrito o que se haya perdido.

Inspección de sólo lectura; no se reenvió el formulario ni se modificaron archivos, credenciales, datos o servicios.


## Respaldo previo al reinicio controlado de MariaDB PROD (3-dic-2026)

Por autorización expresa del usuario, se detuvieron únicamente los servicios `web` y `db` del proyecto `encit-revista-prod`. El directorio persistente de MariaDB `/srv/encit/data/revista/prod/mariadb` se respaldó antes de cualquier recreación:

- Archivo: `/root/encit-revista-prod-mariadb-pre-reset-20261203-134338.tar`
- Tamaño reportado: 150 MiB
- Permisos reportados: `0600`, propietario `root:root`
- `tar -tf` terminó correctamente (archivo legible).
- SHA-256 reportado: `7620ef69a0274e53a8ac35a34e2fb4d238569960b47025ff2c832be1d50126bf`

Al documentar este hito, `web` y `db` permanecen detenidos. No se ha borrado ni recreado el directorio de MariaDB; `config.inc.php`, `files`, `public` y `cache` se conservan. `worker` y `scheduler` no se han iniciado.

## Apartado del directorio MariaDB y preparación del directorio nuevo en PROD (3-dic-2026)

Después de verificar el respaldo previo, el administrador apartó el directorio persistente anterior:

- Directorio anterior: `/srv/encit/data/revista/prod/mariadb.pre-reset-20261203`.
- Directorio nuevo: `/srv/encit/data/revista/prod/mariadb`.
- Ambos muestran propietario y grupo numéricos `999:999` y modo `750`. El nombre textual `UNKNOWN:systemd-journal` corresponde a la resolución local de esos identificadores numéricos; no se modificó el UID/GID.
- La búsqueda de contenido en el directorio nuevo no devolvió entradas, por lo que quedó vacío al momento de la comprobación.

El directorio anterior y el respaldo TAR verificado se conservan; no se eliminaron datos. Los servicios `web` y `db` continúan detenidos. No se ha recreado ni iniciado MariaDB con el directorio nuevo. Se conservan sin cambios `config.inc.php`, `files`, `public` y `cache`; `worker` y `scheduler` siguen detenidos.

## Inicialización de MariaDB en el directorio persistente nuevo (3-dic-2026)

Después de apartar el directorio de datos anterior y crear el directorio vacío con UID/GID numéricos `999:999` y modo `750`, el administrador inició exclusivamente el servicio `db` del proyecto `encit-revista-prod`. Docker reportó el contenedor `encit-revista-prod-db-1` como iniciado; la inspección posterior de Compose informó estado `Up` y `healthy`, con la imagen MariaDB 11.8.9 fijada por digest `sha256:e1d5495f445654134f226f55a41ce0da227116f6f27f283101f405c794d841fc`.

Una consulta de sólo lectura a `information_schema.SCHEMATA` y `mysql.user`, ejecutada como root dentro del contenedor sin imprimir contraseñas, devolvió la base `ojs` y el usuario `ojs` con host `%`. Esto confirma que la inicialización de MariaDB creó la base y la cuenta esperadas. No se ha comprobado todavía la autenticación de `ojs` desde el contenedor web contra esta instancia recién creada.

Al cierre de esta validación, sólo `db` está iniciado. `web`, `worker` y `scheduler` permanecen detenidos. Se conservan el respaldo TAR y el directorio de datos anterior; no se han eliminado. No se modificaron `config.inc.php`, `files`, `public` ni `cache`.

## Validación de conexión OJS con la MariaDB reinicializada (3-dic-2026)

Tras iniciar exclusivamente los servicios `db` y `web` (sin iniciar `worker` ni `scheduler`), se ejecutó una prueba PDO desde el contenedor `web` usando los parámetros de `/var/www/html/config.inc.php`, sin imprimir credenciales. Resultado: conexión exitosa; `CURRENT_USER()` devolvió `ojs@%`; y la instrucción `SET time_zone = '-06:00'` se ejecutó correctamente.

La prueba confirma que las credenciales de la configuración OJS autentican contra la instancia MariaDB recién inicializada y que la operación SQL que había fallado durante el instalador funciona desde el contenedor web. La instalación OJS todavía no se ha reintentado; este resultado no demuestra por sí solo que el formulario de instalación haya concluido.


## Aclaración del hostname MariaDB y estado del instalador (3-dic-2026)

El administrador corrigió la aclaración previa: el hostname correcto de MariaDB desde OJS es `db`, coincidente con el nombre del servicio Compose. La mención anterior a `bd` fue errónea y queda rectificada; no se requiere alias DNS adicional ni cambio del nombre del servicio.

El administrador informó que el instalador continuó y luego devolvió un timeout. Tras revisar el hostname, confirmó que `db` es el nombre correcto. El envío posterior volvió a mostrar el error SQLSTATE `HY000` / código `1045`: acceso denegado para `ojs` desde `172.19.0.3`, con conexión Laravel `mysql`, host `db`, base `ojs`, durante `SET time_zone = '-06:00'`.

La IP `172.19.0.3` corresponde al origen reportado por MariaDB para la conexión del contenedor web; el mensaje no indica un fallo de resolución del hostname. Las pruebas independientes anteriores desde `web`, usando los parámetros de `config.inc.php`, sí autenticaron como `ojs@%` y ejecutaron `SET time_zone`. Sin embargo, el código de `PKPInstall::preInstall()` reemplaza la configuración Laravel con los parámetros recibidos del formulario antes de ejecutar esa sentencia. Por tanto, el valor de `databasePassword` recibido en el POST sigue siendo el principal punto pendiente de contrastar. No se ha demostrado todavía la causa exacta.

No se debe cambiar el hostname ni reinicializar otra vez MariaDB por este síntoma. La instalación no está confirmada como completada; no se ha verificado la creación de la cuenta administradora. `worker` y `scheduler` permanecen detenidos.


## Diagnóstico y resolución del límite del campo de contraseña del instalador OJS PROD (3-dic-2026)

Se comparó la longitud del valor de `MARIADB_PASSWORD` en el archivo `.env` de PROD con la definición del campo de contraseña del formulario OJS:

- La longitud reportada para `MARIADB_PASSWORD` era de **64 caracteres**. El valor no se imprimió ni se incorporó a la documentación.
- `/var/www/html/lib/pkp/templates/install/install.tpl` define el campo `databasePassword` con `maxlength="60"`.
- `InstallForm::readInputData()` incluye `databasePassword` entre las variables leídas desde el formulario.
- `PKPInstall::preInstall()` construye la conexión Laravel con el valor recibido en `getParam('databasePassword')`; el instalador no toma automáticamente la variable `MARIADB_PASSWORD` del entorno.

El límite HTML de 60 caracteres explica por qué una contraseña de 64 caracteres podía truncarse al introducirla en el formulario y producir el rechazo MariaDB 1045. Se consideraron dos alternativas: modificar el template upstream para ampliar el límite o ajustar la contraseña de la cuenta de aplicación. Se decidió conservar el template original de OJS y utilizar una contraseña de **60 caracteres**, evitando una modificación de código y la necesidad de reconstruir/publicar otra imagen.

### Rotación de la contraseña de aplicación y validación

Con autorización expresa del administrador se generó una nueva contraseña aleatoria hexadecimal de 60 caracteres y se sincronizó en los tres puntos necesarios:

- Contraseña de la cuenta MariaDB `'ojs'@'%'`.
- Variable `MARIADB_PASSWORD` del archivo PROD `/srv/encit/apps/revista/prod/.env`.
- Parámetro `[database] password` de `/srv/encit/data/revista/prod/config/config.inc.php`.

Se crearon respaldos protegidos de los dos archivos antes de modificarlos. No se documenta el valor de la contraseña. La comprobación posterior confirmó que `.env` y `config.inc.php` contienen el mismo valor y que su longitud es exactamente 60 caracteres.

El administrador ejecutó después una prueba PHP desde el contenedor OJS `web`, leyendo la configuración efectiva de `config.inc.php`. Resultado:

```text
OK: autenticación OJS-MariaDB; ojs@% / ojs
```

**Conclusión:** la autenticación desde el contenedor web hacia MariaDB está validada con la nueva contraseña y la base `ojs`. La decisión final fue no modificar `install.tpl`, no reconstruir ni publicar otra imagen y no recrear/reiniciar los contenedores por esta rotación. La sincronización de archivos y la autenticación directa están confirmadas; todavía no se ha confirmado que el formulario de instalación haya concluido ni que se haya creado la cuenta administradora.

No se imprimieron ni documentaron contraseñas. No se iniciaron `worker` ni `scheduler`; permanecen detenidos.

## Corrección del montaje de config.inc.php tras la rotación de contraseña (3-dic-2026)

Al comparar la longitud de la contraseña configurada en el archivo persistente de PROD con la que leía el contenedor `web`, se obtuvo:

- Archivo persistente `/srv/encit/data/revista/prod/config/config.inc.php`: **60 caracteres**.
- Archivo montado dentro de `web` (`/var/www/html/config.inc.php`): **64 caracteres**.

La discrepancia confirmó que el contenedor seguía leyendo el archivo anterior pese a que el archivo persistente ya contenía la contraseña rotada. Se recreó exclusivamente el servicio `web` mediante Compose con `--no-deps --force-recreate`; no se reconstruyó la imagen ni se reinició MariaDB.

Después de recrear `web`, una lectura PHP de sólo lectura dentro del contenedor confirmó que `/var/www/html/config.inc.php` ya contiene una contraseña de **60 caracteres**, coincidente en longitud con el archivo persistente. No se imprimió ni documentó el secreto.

**Estado:** queda corregido y validado el montaje de la configuración en `web`. Está pendiente reintentar el formulario del instalador introduciendo la contraseña actualizada de 60 caracteres y comprobar si concluye la instalación. No se ha confirmado todavía la creación de la cuenta administradora. Los servicios `worker` y `scheduler` permanecen detenidos.


## Reinicio limpio de MariaDB PROD y reactivación de OJS web (3-dic-2026)

Por autorización expresa del administrador se detuvieron exclusivamente los servicios `web` y `db` del proyecto `encit-revista-prod`. Después se eliminaron los tres elementos previamente identificados:

- Directorio de datos MariaDB anterior: `/srv/encit/data/revista/prod/mariadb`.
- Directorio de datos apartado: `/srv/encit/data/revista/prod/mariadb.pre-reset-20261203`.
- Respaldo TAR: `/root/encit-revista-prod-mariadb-pre-reset-20261203-134338.tar`.

Se creó un directorio MariaDB nuevo en la ruta persistente habitual, con UID/GID numéricos `999:999` y modo `750`. El comando de preparación terminó con el mensaje `OK: directorio MariaDB nuevo preparado.`

A continuación, el administrador inició exclusivamente `db`. Docker reportó el contenedor `encit-revista-prod-db-1` como iniciado y la comprobación posterior de salud devolvió `healthy`. Después se inició exclusivamente `web`, cuyo contenedor `encit-revista-prod-web-1` fue reportado como iniciado.

**Estado al cierre:** MariaDB está saludable y OJS web está iniciado sobre la base de datos recién inicializada. La instalación OJS debe retomarse desde el asistente; todavía no se ha confirmado que el formulario concluya ni que se haya creado la cuenta administradora. No se iniciaron `worker` ni `scheduler`. Se conservaron `config.inc.php`, `files`, `public` y `cache`; no se reconstruyó ni publicó una imagen nueva.

## Instalación OJS PROD completada y acceso administrativo validado (3-dic-2026)

El administrador confirmó que el asistente de instalación de OJS terminó correctamente y que pudo iniciar sesión en el sitio público de Xitle con las credenciales administrativas creadas durante la instalación:

`https://xitle.encit.unam.mx/index.php/index/es/login`

La confirmación posterior del administrador es que el acceso autenticado funciona correctamente. Este resultado valida el funcionamiento de la aplicación web y el acceso al panel mediante la cuenta administrativa. No se documentan el nombre de usuario, la contraseña ni el contenido de `config.inc.php`.

Después de completar el instalador, OJS indicó que no podía reescribir automáticamente el archivo de configuración. El administrador aplicó el contenido final generado por el instalador en el archivo persistente `/srv/encit/data/revista/prod/config/config.inc.php` y recreó exclusivamente el servicio `web` con Compose (`--no-deps --force-recreate web`) para que el contenedor tomara el archivo actualizado. Docker reportó:

```text
[+] up 1/1
 ✔ Container encit-revista-prod-web-1 Started
```

**Estado confirmado:** instalación OJS PROD completada; inicio de sesión administrativo exitoso; servicio `web` iniciado tras aplicar la configuración final. Los servicios `worker` y `scheduler` no se han iniciado y permanecen fuera del alcance de esta validación. No se reconstruyó ni publicó una imagen nueva.



## Inicio de worker y scheduler de OJS PROD (3-dic-2026)

Tras confirmar la instalación OJS y el acceso administrativo, el administrador autorizó iniciar exclusivamente los servicios `worker` y `scheduler` del proyecto Compose `encit-revista-prod`. Se ejecutó en el host `produccion`:

```bash
sudo docker compose --env-file .env -f compose.yaml up -d --no-deps worker scheduler
```

Docker Compose reportó:

```text
[+] up 2/2
 ✔ Container encit-revista-prod-scheduler-1 Started
 ✔ Container encit-revista-prod-worker-1    Started
```

**Resultado:** Docker confirmó el inicio de ambos contenedores. Esta salida acredita que fueron iniciados, pero no constituye una comprobación independiente de procesamiento de trabajos, ejecución del scheduler ni estado `healthy`. No se recrearon ni reiniciaron `web` o `db`, no se reconstruyó ni publicó una imagen y no se modificó la configuración de PROD.


## Comprobación pública posterior a la instalación de OJS PROD (4-dic-2026)

Se consultó desde el exterior la URL pública `https://xitle.encit.unam.mx/`. La página respondió con la interfaz de OJS y mostró el encabezado **Revistas** junto con el mensaje **«No hay revistas disponibles»**.

**Conclusión acotada:** el dominio HTTPS está atendiendo solicitudes y entrega la página pública de OJS. La respuesta confirma disponibilidad HTTP de la aplicación en el momento de la consulta; no equivale a una comprobación de estado de todos los contenedores, procesamiento de colas, scheduler, correo ni operación editorial. El mensaje mostrado indica que no hay revistas disponibles en la página pública en ese momento; debe revisarse la configuración/visibilidad editorial antes de considerar completa la publicación de contenido.

Este resultado se complementa con los hitos reportados el 3-dic-2026 en este documento: instalación OJS PROD completada, inicio de sesión administrativo validado y arranque de los servicios `worker` y `scheduler`. El arranque de estos dos servicios no acredita por sí solo ejecución correcta de tareas.

**Pendiente de verificación operativa:** obtener una inspección contemporánea de `docker compose ps` y estado/health de `web`, `db`, `worker` y `scheduler`; revisar logs recientes sin exponer secretos; comprobar ejecución efectiva del scheduler/colas; verificar correo SMTP y respaldos/restauración. No se realizaron cambios en producción durante esta consulta pública.
