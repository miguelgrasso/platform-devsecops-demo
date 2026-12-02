#!/usr/bin/env bash
# =============================================================================
# smoke-test.sh: despliega la API en Kubernetes y comprueba que responde.
#
# Lo usa el job "deploy-smoke" del pipeline sobre un clúster kind, y también
# se puede ejecutar a mano contra cualquier clúster del contexto actual.
#
# Por qué existe: que la imagen pase Trivy no garantiza que arranque con las
# restricciones de seguridad (no root, raíz de solo lectura, sin capabilities).
# Este script lo prueba de verdad, en un Kubernetes real.
#
# Variables opcionales:
#   NAMESPACE  namespace de la API         (por defecto: secure-api)
#   TIMEOUT    espera máxima del rollout   (por defecto: 120s)
# =============================================================================

# -e: termina ante el primer error; -u: error si se usa una variable no
# definida; -o pipefail: un fallo en medio de un "a | b" también cuenta.
set -euo pipefail

NAMESPACE="${NAMESPACE:-secure-api}"
TIMEOUT="${TIMEOUT:-120s}"
# Ruta absoluta de k8s/, para poder ejecutar el script desde cualquier carpeta.
K8S_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../k8s" && pwd)"

# Si algo falla, mostrar el estado del despliegue antes de salir.
# Sin esto, en CI solo veríamos "timed out" sin saber por qué.
diagnostico() {
  echo "::group::Diagnóstico del fallo"
  kubectl -n "$NAMESPACE" get all || true
  kubectl -n "$NAMESPACE" describe pods || true
  kubectl -n "$NAMESPACE" logs deploy/secure-api --tail=100 || true
  echo "::endgroup::"
}
trap 'diagnostico' ERR

echo "==> Aplicando manifiestos de $K8S_DIR"
# -k (Kustomize) en vez de -f: garantiza que el Namespace se cree primero.
kubectl apply -k "$K8S_DIR"

echo "==> Esperando a que el Deployment esté disponible (máx. $TIMEOUT)"
# rollout status termina con error si el pod no llega a estar listo
# (imagen que no arranca, probe que falla, pod rechazado por seguridad...).
kubectl -n "$NAMESPACE" rollout status deploy/secure-api --timeout="$TIMEOUT"

echo "==> Llamando a /health a través del proxy de la API de Kubernetes"
# Se usa el proxy del API server en lugar de "kubectl port-forward":
# no deja procesos en segundo plano ni abre puertos en el runner.
# Se reintenta unos segundos por si el Service tarda en tener endpoints.
for intento in 1 2 3 4 5; do
  if respuesta="$(kubectl get --raw "/api/v1/namespaces/${NAMESPACE}/services/secure-api:http/proxy/health")"; then
    break
  fi
  echo "    intento $intento fallido; reintentando en 3 s"
  sleep 3
done
echo "    respuesta: ${respuesta:-<vacía>}"

# Comprobación del contenido, no solo del código HTTP.
if [[ "${respuesta:-}" != *'"status":"UP"'* ]]; then
  echo "ERROR: /health no devolvió status UP" >&2
  diagnostico
  exit 1
fi

echo "==> Smoke test OK"
