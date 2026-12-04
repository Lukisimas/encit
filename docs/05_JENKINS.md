# Jenkins institucional

Un único Jenkins atiende todos los repositorios.

## Convención de ramas

- `feature/*`: build y pruebas, sin despliegue persistente.
- `develop`: despliegue DEV.
- `release/*`: build candidato + TEST; si pasa, crear tag `tested-<sha>`.
- `main`: despliegue de la imagen ya probada, sin reconstrucción.

## Hosts y credenciales

| Credencial Jenkins | Destino | Uso |
|---|---|---|
| `control-deploy-ssh` | `deploy@10.129.100.2` | DEV y TEST |
| `production-deploy-ssh` | `deploy@10.129.101.2` | Producción |
| `gitea-registry` | Registry institucional | Publicación/descarga de imágenes |

Las claves privadas se almacenan únicamente en Jenkins Credentials. La clave pública
correspondiente debe estar autorizada en `~deploy/.ssh/authorized_keys` del host destino.

## Cuenta operativa deploy

La cuenta `deploy` debe aprovisionarse de forma explícita en ambos servidores antes de
configurar los jobs:

1. Crear el grupo y la cuenta si aún no existen (en cada host):

   ```bash
   getent group deploy >/dev/null || sudo groupadd deploy
   id deploy >/dev/null 2>&1 || sudo useradd --create-home --gid deploy --shell /bin/bash deploy
   sudo usermod -aG docker deploy
   ```

2. Instalar su clave pública SSH en `~deploy/.ssh/authorized_keys`, con propietario
   `deploy:deploy`, directorio `0700` y archivo `0600`.
3. En el host de producción, agregar `deploy` al grupo `docker` y comprobar la nueva
   sesión SSH. En el host de control, aplicar el mismo criterio si los pipelines ejecutan
   Docker Compose remotamente.
4. Confirmar que `deploy` puede ejecutar `docker info` y `docker compose version`
   sin sudo.

**Advertencia:** pertenecer al grupo `docker` concede privilegios equivalentes a root.
Debe limitarse a la cuenta técnica de despliegue y protegerse su clave SSH como credencial
privilegiada. No conceder acceso interactivo a personas ni reutilizar esa clave.

El bootstrap de producción no crea la cuenta ni instala claves. Falla de forma segura si
`deploy`, su grupo primario o el grupo `docker` no existen, o si no tiene membresía
efectiva en `docker`. También prepara `/data/encit/backups/<app>/prod` como
`deploy:deploy`, modo `0700`.

## Seguridad y operación

- `gitea-registry`: usuario/token para Registry.
- Credenciales específicas de secretos sólo cuando el pipeline realmente las requiera.
- No montar `/var/run/docker.sock` del host en Jenkins. El paquete usa Docker-in-Docker separado.
- Los despliegues de producción deben respaldar antes de actualizar y utilizar exclusivamente
  la imagen marcada como probada en TEST.
- No guardar archivos `.env`, claves privadas ni tokens en Git.

## Validaciones automatizadas

El workflow `Validate infrastructure package` se ejecuta en cada Pull Request y push a
`main` o `docs/**`. Ejecuta la validación del paquete, comprueba sintaxis Bash y valida
la configuración de Compose para los entornos declarados mediante sus archivos
`.env.example`. Un resultado verde confirma validaciones estáticas; no acredita conectividad
SSH, membresía real de `deploy`, acceso a Docker en los hosts ni disponibilidad de servicios.

## Estado de aprovisionamiento SSH para TEST (3-dic-2026)

El aprovisionamiento local de la cuenta técnica en el host `pruebas`
(`10.129.100.2`) ya fue realizado y verificado mediante comandos ejecutados
por el administrador:

- Cuenta `deploy`: UID 988, grupo primario `deploy` (GID 988) y grupo
  suplementario `docker` (GID 989).
- Contraseña de `deploy`: bloqueada.
- `/home/deploy` y `/home/deploy/.ssh`: propietario `deploy:deploy`,
  permisos `0700`.
- Clave pública Ed25519 dedicada a TEST instalada como
  `/home/deploy/.ssh/authorized_keys`, propietario `deploy:deploy`,
  permisos `0600`. Huella de la clave cliente:
  `SHA256:1xKT7Kv3z0PNWcI6XPaZeioeb1FaQKg1veMa2hnYVow`.
- Clave de host Ed25519 reportada directamente desde `pruebas`:
  `SHA256:yuI+JTnSFm2M1iEYVvrZU9Hk6cNBTvFhA8GK5Amzn00`.

La pertenencia de `deploy` al grupo `docker` implica privilegios equivalentes
a root y debe tratarse como acceso privilegiado. La cuenta no recibió sudo general.
La huella de host debe compararse con la que presente el servidor al preparar el
conocido de Jenkins; no se debe desactivar `StrictHostKeyChecking`.

La credencial Jenkins `control-deploy-ssh` ya fue creada y confirmada por el
administrador. La clave de host Ed25519 de `10.129.100.2` se obtuvo con
`ssh-keyscan` y su huella se comparó con la huella verificada directamente en
el host; ambas coincidieron (`SHA256:yuI+JTnSFm2M1iEYVvrZU9Hk6cNBTvFhA8GK5Amzn00`).
La entrada se instaló en `/var/jenkins_home/.ssh/known_hosts`, persistente bajo
`/srv/encit/data/jenkins/home/.ssh/known_hosts`, con directorio modo `0700` y
archivo modo `0600`. La lectura se comprobó desde el contenedor mediante
`docker exec --user jenkins`: `id` confirmó UID/GID 1000 y el test de lectura
reportó `KNOWN_HOSTS_LEGIBLE`. La conexión SSH desde Jenkins todavía no se ha
probado; tampoco se han confirmado `docker info` ni `docker compose version`
como `deploy`. El canal Jenkins → SSH → Docker del host TEST aún no está validado.

El estado de `deploy` y de `production-deploy-ssh` en producción no se verificó.
DinD continúa siendo el daemon aislado de build; el despliegue previsto utiliza el
Docker Engine del host TEST a través de SSH, no el daemon DinD.

### Pasos pendientes para completar la validación

1. Probar desde el contexto del job una conexión SSH no interactiva y de sólo lectura
   utilizando `control-deploy-ssh` y la clave de host fijada en `known_hosts`.
2. Confirmar `id`, `docker info` y `docker compose version` como `deploy`,
   sin sudo y sin ejecutar operaciones Compose que cambien servicios.
3. Registrar los resultados antes de habilitar cualquier etapa de despliegue.

**Límite operativo:** se documenta el aprovisionamiento local TEST y las huellas
reportadas; no se afirma que la credencial Jenkins o la conectividad SSH estén listas.
No se ha desplegado, reiniciado ni recreado OJS o MariaDB. PROD permanece fuera del
alcance y no se ha modificado.
