#!/usr/bin/env bash
# =============================================================================
# Limpieza: revierte los escenarios de demo.
#
#   1. Cierra los PRs de las ramas demo/* (si hay GitHub CLI).
#   2. Borra las ramas demo/* en origin y en local.
#   3. Verifica que main no contiene ni el secreto falso ni la dependencia
#      vulnerable.
#
# Pide confirmación antes de borrar (o DEMO_YES=1 para no preguntar).
# Idempotente: si no hay nada que limpiar, no falla.
#
# Nota: al cerrar un PR, GitHub conserva sus commits en refs/pull/N/head.
# Con un secreto FALSO no importa. Con uno real, lo único que protege es
# revocarlo (ver docs/preguntas-frecuentes.md).
# =============================================================================
set -euo pipefail

# shellcheck source=docs/demo/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

RAMAS=(demo/secreto-falso demo/dependencia-vulnerable)

git checkout -q main
git fetch -q --prune origin 2>/dev/null || echo "    (sin conexión con origin; solo limpieza local)"

echo "Se limpiarán estas ramas (local y origin): ${RAMAS[*]}"
if ! confirmar "¿Continuar?"; then
  echo "Cancelado."
  exit 0
fi

for rama in "${RAMAS[@]}"; do
  echo "==> $rama"
  if command -v gh >/dev/null 2>&1; then
    # Cerrar el PR abierto de esa rama, si existe.
    pr="$(gh pr list --head "$rama" --state open --json number --jq '.[0].number' 2>/dev/null || true)"
    if [[ -n "$pr" ]]; then
      gh pr close "$pr" --comment "Demo terminada: se revierte con docs/demo/99-limpieza.sh" >/dev/null
      echo "    PR #$pr cerrado"
    fi
  fi
  if git ls-remote --exit-code --heads origin "$rama" >/dev/null 2>&1; then
    git push -q origin --delete "$rama"
    echo "    rama remota borrada (GitHub cierra su PR automáticamente)"
  fi
  if git show-ref --quiet "refs/heads/$rama"; then
    git branch -q -D "$rama"
    echo "    rama local borrada"
  fi
done

echo "==> Verificando que main está limpio"
problemas=0
if [[ -e demo-credentials.env ]] || git log main --format= --name-only | grep -qx 'demo-credentials.env'; then
  echo "    ERROR: demo-credentials.env aparece en main o en su historial" >&2
  problemas=1
fi
if grep -q 'log4j-core' pom.xml; then
  echo "    ERROR: pom.xml de main contiene log4j-core" >&2
  problemas=1
fi
if (( problemas )); then
  echo "main NO está limpio. Revisa los mensajes anteriores." >&2
  exit 1
fi
echo "    OK: main no contiene el secreto falso ni la dependencia vulnerable"
