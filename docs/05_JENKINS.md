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

La comprobación operativa compartida por el administrador confirmó que, en el host
`pruebas` (`10.129.100.2`), la cuenta local `deploy` no existe: `id deploy`
respondió `no such user`. El administrador confirmó también que la credencial Jenkins
`control-deploy-ssh` no existe. Por tanto, el canal Jenkins → SSH → Docker del host
TEST todavía no está aprovisionado y no se ha validado una conexión remota de despliegue.

Esta comprobación no determina el estado de `deploy` ni de
`production-deploy-ssh` en el host productivo; ambos permanecen fuera del alcance de
esta verificación. Tampoco implica que Jenkins deba conectarse al Docker-in-Docker para
desplegar: DinD continúa siendo el daemon aislado de build, mientras que el despliegue
remoto previsto utiliza el Docker Engine del host TEST a través de SSH.

### Secuencia de aprovisionamiento propuesta para TEST

1. En una sesión administrativa del host `pruebas`, comprobar los grupos `deploy` y
   `docker`, crear la cuenta técnica `deploy` si no existe y añadirla al grupo
   `docker`. No conceder sudo general. La pertenencia a `docker` equivale en la
   práctica a privilegios root y debe tratarse como acceso privilegiado.
2. Generar un par Ed25519 dedicado a TEST en un equipo administrativo confiable. Proteger
   la clave privada con frase de paso; no generarla dentro del repositorio ni guardarla en
   Gitea, GitHub, el workspace del job o archivos compartidos. No reutilizar la clave de
   PROD.
3. Instalar únicamente la clave pública en
   `/home/deploy/.ssh/authorized_keys` del host TEST. Verificar propietario
   `deploy:deploy`, directorio `.ssh` en modo `0700` y archivo
   `authorized_keys` en modo `0600`.
4. En Jenkins, crear una credencial de tipo **SSH Username with private key**, con ID
   `control-deploy-ssh`, usuario `deploy`, clave privada y frase de paso. Darle el
   ámbito mínimo que permita usarla al job de despliegue; no almacenar la clave privada
   en el repositorio ni imprimirla en logs.
5. Fijar y verificar la host key SSH de `10.129.100.2`; no desactivar la comprobación
   de identidad del servidor ni aceptar automáticamente una clave no verificada.
6. Probar desde el contexto del job una conexión SSH de sólo lectura y confirmar la
   identidad remota. Después, validar `docker info` y
   `docker compose version` como `deploy`, sin sudo. Estas pruebas no deben ejecutar
   `docker compose pull`, `up`, `down` ni modificar servicios.
7. Documentar los resultados observados antes de habilitar cualquier etapa de despliegue.

**Límite operativo:** esta sección registra el estado y el procedimiento propuesto; no
afirma que la cuenta, las claves o la credencial ya se hayan creado. No se han ejecutado
cambios en `pruebas`, Jenkins, PROD ni en los servicios OJS/MariaDB. La autorización
para aprovisionar el acceso no constituye por sí sola autorización para desplegar o
reiniciar servicios.
