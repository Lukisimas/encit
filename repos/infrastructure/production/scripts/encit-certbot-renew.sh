#!/usr/bin/env bash
# Renovación Let's Encrypt de Xitle y recarga controlada de Nginx.
# Instalar como root:root, modo 0750. No habilita ni programa su ejecución.

set -Eeuo pipefail

readonly PROJECT_DIR="/srv/encit/platform/production"
readonly LETSENCRYPT_DIR="${PROJECT_DIR}/letsencrypt"
readonly WEBROOT_DIR="${PROJECT_DIR}/acme-webroot"
readonly CERT_FILE="${LETSENCRYPT_DIR}/live/xitle.encit.unam.mx/fullchain.pem"
readonly CERTBOT_IMAGE="certbot/certbot@sha256:c5698da859429ccee0fcc299a8000368198222d1f9e789ab6e388b491e8ce06d"
readonly LOCK_FILE="/run/lock/encit-certbot-renew.lock"

log() {
  printf '[%s] %s\n' "$(date --iso-8601=seconds)" "$*"
}

die() {
  log "ERROR: $*"
  exit 1
}

for command_name in docker openssl flock sed date; do
  command -v "$command_name" >/dev/null 2>&1 ||
    die "No se encuentra el comando requerido: $command_name"
done

docker compose version >/dev/null 2>&1 ||
  die "Docker Compose no está disponible mediante el plugin de Docker."

[[ -d "$PROJECT_DIR" ]] || die "No existe el directorio Compose: $PROJECT_DIR"
[[ -d "$LETSENCRYPT_DIR" ]] || die "No existe el estado de Certbot: $LETSENCRYPT_DIR"
[[ -d "$WEBROOT_DIR" ]] || die "No existe el webroot ACME: $WEBROOT_DIR"
[[ -s "$CERT_FILE" ]] || die "No existe o está vacío el certificado: $CERT_FILE"

# Evita ejecuciones simultáneas, incluidas las iniciadas manualmente.
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  log "Ya hay otra renovación en ejecución; no se inicia una segunda instancia."
  exit 0
fi

compose() {
  docker compose --project-directory "$PROJECT_DIR" "$@"
}

certificate_fingerprint() {
  openssl x509 -in "$CERT_FILE" -noout -fingerprint -sha256 |
    sed 's/^.*=//; s/://g'
}

log "Comprobando imagen Certbot fijada por digest."
docker image inspect "$CERTBOT_IMAGE" >/dev/null 2>&1 ||
  die "La imagen Certbot requerida no está disponible localmente: $CERTBOT_IMAGE"

log "Comprobando que el servicio proxy está en ejecución."
proxy_id="$(compose ps --status running -q proxy)"
[[ -n "$proxy_id" ]] || die "El servicio Compose proxy no está en ejecución."

before="$(certificate_fingerprint)"
[[ -n "$before" ]] || die "No se pudo obtener la huella SHA-256 del certificado vigente."
log "Huella SHA-256 del certificado capturada."

log "Iniciando certbot renew no interactivo."
docker run --rm --pull never --network bridge \
  --volume "${LETSENCRYPT_DIR}:/etc/letsencrypt" \
  --volume "${WEBROOT_DIR}:/var/www/certbot" \
  "$CERTBOT_IMAGE" renew --non-interactive

after="$(certificate_fingerprint)"
[[ -n "$after" ]] || die "No se pudo leer el certificado después de la renovación."

if [[ "$before" == "$after" ]]; then
  log "El certificado no cambió; no se requiere recarga de Nginx."
  exit 0
fi

log "Se detectó un certificado nuevo; comprobando su vigencia."
openssl x509 -in "$CERT_FILE" -noout -checkend 0 ||
  die "El certificado nuevo no es válido en este momento."

log "Validando configuración Nginx antes de recargar."
compose exec -T proxy nginx -t ||
  die "nginx -t falló; no se enviará la señal de recarga."

log "Solicitando recarga graceful de Nginx."
compose exec -T proxy nginx -s reload ||
  die "Falló la señal de recarga de Nginx."

log "Renovación detectada y recarga de Nginx solicitada correctamente."
