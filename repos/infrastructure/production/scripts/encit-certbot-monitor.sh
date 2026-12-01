#!/usr/bin/env bash
set -Eeuo pipefail

readonly PROJECT_DIR="/srv/encit/platform/production"
readonly CERT_FILE="$PROJECT_DIR/letsencrypt/live/xitle.encit.unam.mx/fullchain.pem"
readonly PROXY_CONTAINER="encit-production-platform-proxy-1"
readonly RENEW_TIMER="encit-certbot-renew.timer"
readonly RENEW_SERVICE="encit-certbot-renew.service"
readonly HOSTNAME="xitle.encit.unam.mx"
readonly WARN_SECONDS=$((30 * 24 * 60 * 60))
readonly CRIT_SECONDS=$((14 * 24 * 60 * 60))

log() { printf '[%s] %s\n' "$(date --iso-8601=seconds)" "$*"; }
fail() { log "CRITICO: $*"; exit 1; }
warn() { log "ADVERTENCIA: $*"; }

for command_name in date systemctl openssl docker curl; do
  command -v "$command_name" >/dev/null 2>&1 || fail "Falta dependencia: $command_name"
done

log "Inicio de supervisión local de Xitle."

# Timer: debe estar cargado, habilitado y esperando una ejecución.
timer_state="$(systemctl is-active "$RENEW_TIMER" 2>/dev/null || true)"
timer_enabled="$(systemctl is-enabled "$RENEW_TIMER" 2>/dev/null || true)"
next_run="$(systemctl show "$RENEW_TIMER" -p NextElapseUSecRealtime --value 2>/dev/null || true)"

[[ "$timer_state" == "active" ]] || fail "Timer $RENEW_TIMER no está activo (estado: ${timer_state:-desconocido})."
[[ "$timer_enabled" == "enabled" ]] || fail "Timer $RENEW_TIMER no está habilitado (estado: ${timer_enabled:-desconocido})."
[[ -n "$next_run" ]] || fail "El timer no informa próxima ejecución."
log "Timer de renovación activo/habilitado; próxima ejecución: $next_run."

# La última ejecución fallida se considera crítica. Un oneshot exitoso queda inactive.
renew_result="$(systemctl show "$RENEW_SERVICE" -p Result --value 2>/dev/null || true)"
if [[ "$renew_result" == "failed" ]]; then
  fail "La última ejecución registrada de $RENEW_SERVICE terminó en failed."
fi
log "Resultado persistente de la unidad de renovación: ${renew_result:-no disponible}."

# Certificado en disco y umbrales de vigencia.
[[ -s "$CERT_FILE" ]] || fail "No existe o está vacío el certificado: $CERT_FILE"
openssl x509 -in "$CERT_FILE" -noout >/dev/null 2>&1 || fail "OpenSSL no puede leer el certificado."
if ! openssl x509 -in "$CERT_FILE" -checkend "$CRIT_SECONDS" -noout >/dev/null 2>&1; then
  fail "Certificado con 14 días o menos de vigencia."
elif ! openssl x509 -in "$CERT_FILE" -checkend "$WARN_SECONDS" -noout >/dev/null 2>&1; then
  warn "Certificado con menos de 30 días de vigencia."
else
  log "Certificado en disco con más de 30 días de vigencia."
fi
expiry_line="$(openssl x509 -in "$CERT_FILE" -noout -enddate)"
expiry="${expiry_line#*=}"
log "Expiración del certificado: $expiry."

# El proxy debe seguir ejecutándose.
proxy_running="$(docker inspect --format '{{.State.Running}}' "$PROXY_CONTAINER" 2>/dev/null || true)"
[[ "$proxy_running" == "true" ]] || fail "El contenedor proxy $PROXY_CONTAINER no está en ejecución."
log "Contenedor proxy en ejecución."

# TLS se valida con la confianza del sistema. HTTP 503 es esperado mientras OJS no esté desplegado;
# 200 también es válido. Otros códigos HTTP se consideran fallo de servicio.
set +e
https_result="$(curl --silent --show-error --output /dev/null \
  --connect-timeout 5 --max-time 15 \
  --write-out '%{http_code} %{ssl_verify_result}' \
  --resolve "$HOSTNAME:443:127.0.0.1" "https://$HOSTNAME/" 2>&1)"
curl_status=$?
set -e
[[ $curl_status -eq 0 ]] || fail "Falló la conexión HTTPS/TLS local: $https_result"
http_code="${https_result%% *}"
tls_result="${https_result##* }"
[[ "$tls_result" == "0" ]] || fail "La validación TLS devolvió ssl_verify_result=$tls_result."
case "$http_code" in
  200|503) log "HTTPS/TLS correcto (HTTP $http_code, ssl_verify_result=0)." ;;
  *) fail "Respuesta HTTP inesperada del vhost: $http_code." ;;
esac

log "Supervisión finalizada sin fallos críticos."
