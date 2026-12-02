#!/usr/bin/env bash
# =============================================================================
# sonar-setup.sh: prepara un SonarQube Community recién arrancado y genera un
# token de análisis.
#
# Qué hace:
#   1. Espera a que SonarQube esté operativo (status UP).
#   2. Cambia la contraseña por defecto de admin (admin/admin).
#   3. Genera un token de análisis global, que es lo que usa Maven para
#      enviar resultados (nunca la contraseña).
#   4. Exporta SONAR_TOKEN a $GITHUB_ENV (en CI) y lo enmascara en los logs.
#
# Por qué: el SonarQube del pipeline es efímero (service container que muere
# con el job). No hay un servidor permanente donde guardar un token, así que
# se genera uno en cada ejecución. No hace falta configurar ningún secreto en
# GitHub.
#
# Variables de entorno:
#   SONAR_HOST_URL        (por defecto http://localhost:9000)
#   SONAR_ADMIN_PASSWORD  contraseña nueva de admin; obligatoria
#   WAIT_SECONDS          espera máxima (por defecto 300)
#
# Requiere: curl y jq.
# =============================================================================
set -euo pipefail

SONAR_HOST_URL="${SONAR_HOST_URL:-http://localhost:9000}"
WAIT_SECONDS="${WAIT_SECONDS:-300}"
: "${SONAR_ADMIN_PASSWORD:?Falta SONAR_ADMIN_PASSWORD}"  # mayúscula, minúscula, número y símbolo; 12+ caracteres

# ---------------------------------------------------------------------------
# 1. Esperar. /api/system/status no requiere login y pasa por STARTING,
#    DB_MIGRATION_*, y finalmente UP.
# ---------------------------------------------------------------------------
echo "==> Esperando a SonarQube en $SONAR_HOST_URL (máx. ${WAIT_SECONDS}s)"
inicio=$SECONDS
until [[ "$(curl -fsS "$SONAR_HOST_URL/api/system/status" 2>/dev/null | jq -r '.status' 2>/dev/null)" == "UP" ]]; do
  if (( SECONDS - inicio > WAIT_SECONDS )); then
    echo "ERROR: SonarQube no llegó a UP en ${WAIT_SECONDS}s" >&2
    exit 1
  fi
  sleep 5
done
echo "    listo en $((SECONDS - inicio))s"

# ---------------------------------------------------------------------------
# 2. Cambiar la contraseña por defecto. Idempotente: si "admin/admin" ya no
#    funciona, se asume que la contraseña ya es la nueva.
#    admin/admin es la credencial inicial PÚBLICA de toda instalación de
#    SonarQube (está en su documentación); no es un secreto. Justo por eso
#    hay que cambiarla antes de nada.
# ---------------------------------------------------------------------------
CREDENCIAL_INICIAL="admin:admin"
if [[ "$(curl -fsS -u "$CREDENCIAL_INICIAL" "$SONAR_HOST_URL/api/authentication/validate" | jq -r '.valid')" == "true" ]]; then
  echo "==> Cambiando la contraseña por defecto de admin"
  # --fail-with-body: si SonarQube rechaza la contraseña, muestra el motivo.
  curl -sS --fail-with-body -u "$CREDENCIAL_INICIAL" -X POST "$SONAR_HOST_URL/api/users/change_password" \
    --data-urlencode "login=admin" \
    --data-urlencode "previousPassword=admin" \
    --data-urlencode "password=$SONAR_ADMIN_PASSWORD" >/dev/null
fi

# ---------------------------------------------------------------------------
# 3. Generar el token. El nombre incluye la hora para no chocar con uno
#    anterior si el script se repite.
# ---------------------------------------------------------------------------
echo "==> Generando token de análisis"
token="$(curl -fsS -u "admin:$SONAR_ADMIN_PASSWORD" -X POST "$SONAR_HOST_URL/api/user_tokens/generate" \
  --data-urlencode "name=ci-$(date +%s)" \
  --data-urlencode "type=GLOBAL_ANALYSIS_TOKEN" | jq -r '.token')"

if [[ -z "$token" || "$token" == "null" ]]; then
  echo "ERROR: no se pudo generar el token" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# 4. Entregar el token. En GitHub Actions:
#    - "::add-mask::" hace que el valor aparezca como *** en todos los logs.
#    - $GITHUB_ENV lo deja disponible como variable en los pasos siguientes.
#    Fuera de CI se imprime una instrucción para exportarlo.
# ---------------------------------------------------------------------------
if [[ -n "${GITHUB_ENV:-}" ]]; then
  echo "::add-mask::$token"
  echo "SONAR_TOKEN=$token" >>"$GITHUB_ENV"
  echo "==> SONAR_TOKEN exportado a los pasos siguientes"
else
  echo "export SONAR_TOKEN=$token"
fi
