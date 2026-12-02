#!/usr/bin/env bash
# =============================================================================
# sonar-quality-gate.sh: espera a que SonarQube procese el análisis y falla si
# el Quality Gate no está en "OK".
#
# Por qué: "mvn sonar:sonar" solo SUBE el análisis; SonarQube lo procesa
# después, en segundo plano (Compute Engine). Si el pipeline no espera el
# resultado, nunca se entera de que el código no cumple el Quality Gate y
# SonarQube no actúa como gate.
#
# El escáner deja target/sonar/report-task.txt con el "ceTaskUrl" de la tarea
# en curso. Se consulta hasta que termina y luego se pide el estado del gate.
#
# Variables de entorno:
#   SONAR_HOST_URL  (por defecto http://localhost:9000)
#   SONAR_TOKEN     token de análisis (lo genera sonar-setup.sh)
#   REPORT_TASK     (por defecto target/sonar/report-task.txt)
#   WAIT_SECONDS    (por defecto 180)
# =============================================================================
set -euo pipefail

SONAR_HOST_URL="${SONAR_HOST_URL:-http://localhost:9000}"
REPORT_TASK="${REPORT_TASK:-target/sonar/report-task.txt}"
WAIT_SECONDS="${WAIT_SECONDS:-180}"
: "${SONAR_TOKEN:?Falta SONAR_TOKEN}"

if [[ ! -f "$REPORT_TASK" ]]; then
  echo "ERROR: no existe $REPORT_TASK; ¿se ejecutó el análisis?" >&2
  exit 1
fi

# El token va como usuario y la contraseña vacía (convención de SonarQube).
sq() { curl -fsS -u "$SONAR_TOKEN:" "$@"; }

ce_url="$(grep '^ceTaskUrl=' "$REPORT_TASK" | cut -d= -f2-)"
echo "==> Esperando a que SonarQube procese el análisis"
inicio=$SECONDS
while :; do
  estado="$(sq "$ce_url" | jq -r '.task.status')"
  case "$estado" in
    SUCCESS) break ;;
    FAILED|CANCELED) echo "ERROR: la tarea de análisis terminó en $estado" >&2; exit 1 ;;
  esac
  if (( SECONDS - inicio > WAIT_SECONDS )); then
    echo "ERROR: el análisis no terminó en ${WAIT_SECONDS}s" >&2
    exit 1
  fi
  sleep 3
done

analysis_id="$(sq "$ce_url" | jq -r '.task.analysisId')"
resultado="$(sq "$SONAR_HOST_URL/api/qualitygates/project_status?analysisId=$analysis_id")"
gate="$(jq -r '.projectStatus.status' <<<"$resultado")"

echo "==> Quality Gate: $gate"
# Condiciones que no se cumplen (métrica, valor real y umbral), para saber
# qué corregir sin entrar a SonarQube (que desaparece con el job).
jq -r '.projectStatus.conditions[] | select(.status != "OK") |
       "    \(.metricKey): \(.actualValue) (umbral \(.comparator) \(.errorThreshold))"' <<<"$resultado"

[[ "$gate" == "OK" ]]
