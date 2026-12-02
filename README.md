# Arquitectura institucional ENCiT — dos servidores físicos / tres entornos

Este repositorio maestro contiene la configuración y los esqueletos de despliegue para la
infraestructura institucional de la Escuela Nacional de Ciencias de la Tierra (ENCiT).

## Direccionamiento vigente

| Recurso | Dirección |
|---|---|
| Servidor físico de control (DEV/TEST) | `10.129.100.2/28` — VLAN 50 |
| Gateway de VLAN 50 | `10.129.100.1` |
| Servidor físico de producción | `10.129.101.2/28` — VLAN 51 |
| Gateway de VLAN 51 | `10.129.101.1` |
| WAN OPNsense | `132.247.168.166/26` |
| Gateway WAN | `132.247.168.190` |

Las direcciones son las actualmente verificadas en la infraestructura ENCiT. Los cambios de
direccionamiento deben documentarse y validarse antes de modificar los servidores.

## Modelo de operación

- Servidor de control (`10.129.100.2`): Gitea, Registry, Jenkins, DEV y TEST.
- Servidor de producción (`10.129.101.2`): reverse proxy y aplicaciones productivas.
- OPNsense administra firewall, NAT, DNS interno/Unbound y WireGuard.
- El switch capa 3 administra la conectividad de las VLAN según la configuración aprobada.
- Un repositorio / stack independiente por sistema.
- Un solo Gitea y un solo Jenkins para toda la ENCiT.
- Producción nunca reconstruye imágenes: recibe exactamente la imagen validada en TEST.
- Las bases de datos no publican puertos hacia el host.
- Sólo los servicios web que reciben tráfico del proxy se conectan a la red Docker `edge`;
  workers y schedulers permanecen en sus redes internas.
- No se instala BIND en los servidores.

## Servicios y nombres

| Sistema | DEV | TEST | PROD |
|---|---|---|---|
| Portal | `web.dev.encit.unam.mx` | `web.test.encit.unam.mx` | `encit.unam.mx` |
| SIIA | `siia.dev.encit.unam.mx` | `siia.test.encit.unam.mx` | `siia.encit.unam.mx` |
| Revista Xitle (OJS) | `xitle.dev.encit.unam.mx` | `xitle.test.encit.unam.mx` | `xitle.encit.unam.mx` |
| Cursos | `cursos.dev.encit.unam.mx` | `cursos.test.encit.unam.mx` | `cursos.encit.unam.mx` |
| Moodle | `ec.dev.encit.unam.mx` | `ec.test.encit.unam.mx` | `ec.encit.unam.mx` |

Los nombres DEV y TEST son internos. El nombre público de la revista es
`xitle.encit.unam.mx`; `revista` se conserva únicamente como identificador interno del
repositorio, los stacks, los servicios y las rutas persistentes.

## DNS y publicación

- OPNsense/Unbound proporciona resolución interna para `dev.encit.unam.mx`,
  `test.encit.unam.mx` e `infra.encit.unam.mx`.
- Los nombres DEV, TEST e infraestructura no deben publicarse en DNS público.
- El registro público A de `xitle.encit.unam.mx` apunta a la WAN de OPNsense
  (`132.247.168.166`).
- OPNsense reenvía TCP/80 y TCP/443 hacia el servidor de producción (`10.129.101.2`).
- El certificado de Xitle se administra con Certbot/Let's Encrypt en el servidor de producción.

## Validación de publicación de Xitle

El estado reportado del registro DNS y las pruebas de resolución pública, conectividad HTTP/HTTPS y prerrequisitos de Certbot se documentan en [`docs/15_VALIDACION_PUBLICA_XITLE.md`](docs/15_VALIDACION_PUBLICA_XITLE.md). No solicitar el certificado hasta completar desde una red externa la resolución DNS y la prueba de acceso HTTP por TCP/80.

## Mapa de repositorios y fuente de verdad (2-dic-2026)

**No confundir estos tres repositorios:**

| Repositorio | Función | Qué contiene / qué gobierna |
|---|---|---|
| Gitea encit/encit-infrastructure | **Fuente operativa de infraestructura** | Compose y plantillas por sistema/entorno bajo repos/<sistema>/deploy/; Jenkinsfiles, proxy y plataforma común. El checkout Jenkins observado es /srv/encit/data/jenkins/home/workspace/prueba-gitea. |
| Gitea encit/revista | **Implementación de la imagen OJS** | Dockerfile/imagen, configuración PHP y código de construcción OJS. No sustituye al repositorio maestro de infraestructura. |
| GitHub Lukisimas/encit | **Documentación, revisión y espejo documental** | PR #1, arquitectura, evidencias y una copia versionada de manifiestos para revisión. Sus archivos no se aplican automáticamente al Gitea operativo ni al host. |

### Ruta canónica del Compose que utiliza el flujo de infraestructura

En el checkout Jenkins de encit/encit-infrastructure, la ruta es:

- Producción: repos/revista/deploy/production/docker-compose.yml
- Plantilla PROD: repos/revista/deploy/production/.env.example
- TEST: repos/revista/deploy/testing/docker-compose.yml
- DEV: repos/revista/deploy/development/docker-compose.yml
- Pipeline: repos/revista/ci/Jenkinsfile

La ruta es relativa a la raíz del repositorio encit/encit-infrastructure, no a
repos/revista. Si ya se está dentro de repos/revista, la ruta relativa será
deploy/production/docker-compose.yml. No mezclar ambos contextos ni asumir que
un checkout de Jenkins es otro repositorio Git independiente: verificar git rev-parse
--show-toplevel, remoto, rama y HEAD una sola vez al iniciar una revisión.

### Regla de precedencia

Para saber qué Compose **se utiliza realmente**, consultar primero el checkout del
repositorio Gitea encit/encit-infrastructure asociado al pipeline/ejecución concreta,
incluyendo su rama y commit. El archivo del PR GitHub es documentación/espejo de revisión,
no prueba de que ese contenido esté desplegado o sea el que Jenkins consumió. Registrar
por separado SHA/commit de Gitea y SHA/commit de GitHub; nunca inferir sincronización
entre ambos. El repositorio Gitea encit/revista gobierna la construcción de la imagen,
no la ubicación del Compose operativo.

**Prohibido inferir equivalencia por nombres de archivo o carpetas iguales.** Si los
manifiestos difieren, informar la diferencia y cuál checkout/commit ejecutó Jenkins;
no repetir inspecciones de rutas ya establecidas salvo que cambie el pipeline, el checkout,
la rama o el commit.

## Estructura

- `repos/infrastructure`: plataforma común, reverse proxies, Jenkins/Gitea y plantillas de red.
- `repos/infrastructure/network`: intención vendor-neutral para OPNsense y switch capa 3.
- `repos/web-deploy`: portal principal conservando su stack Docker independiente.
- `repos/siia`: Dockerización y modernización progresiva del SIIA.
- `repos/revista`: OJS DEV/TEST/PROD.
- `repos/cursos`: Astro DEV/TEST/PROD, incluyendo sitio y plantillas.
- `repos/moodle`: Moodle DEV/TEST/PROD.
- `docs`: arquitectura, red, seguridad, respaldos y plan de migración.
- `tools`: validación e inicialización.

## Orden recomendado

1. Validar OPNsense, VLAN, DNS interno y publicación de los servicios.
2. Plataforma común en el servidor de control.
3. Portal actual en DEV/TEST, retirando Jenkins de su Compose.
4. Incorporación y modernización gradual de SIIA.
5. OJS/Xitle.
6. Cursos Astro.
7. Moodle.
8. Actualizaciones tecnológicas del portal como proyecto separado.

## Advertencias

- No activar DHCP ENCiT hasta que DGTIC delegue formalmente los ámbitos correspondientes.
- No ejecutar ACL/firewall ni cambios de routing con valores no verificados.
- No almacenar `.env`, claves privadas, volcados o datos personales en Git.
- El código fuente actual del SIIA no fue proporcionado; el paquete contiene infraestructura y
  esqueleto de modernización, pero las dependencias reales deben inventariarse en la VM.
- La versión real de Redis utilizada por el portal debe inventariarse antes de fijarla.
