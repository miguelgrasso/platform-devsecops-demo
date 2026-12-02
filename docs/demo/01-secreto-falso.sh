#!/usr/bin/env bash
# =============================================================================
# Escenario 1: subir un secreto FALSO en una rama y ver cómo el pipeline lo
# bloquea en el job "secrets".
#
# El secreto es inventado y lo dice en su propio valor ("DEMOFAKE"). Tiene el
# formato de una clave de acceso de AWS (AKIA + 16 caracteres), que es lo que
# Gitleaks reconoce. No es válido en AWS: no da acceso a nada.
#
# Por qué no se usa la clave de ejemplo de la documentación de AWS
# (AKIAIOSFODNN7EXAMPLE): Gitleaks la tiene en su lista de permitidos y no la
# marcaría. Comprobado con Gitleaks 8.30.1.
#
# Qué pasa en el PR:
#   - secrets: FALLA. Gitleaks: "leaks found: 1", regla aws-access-token.
#     TruffleHog (--only-verified): pasa, porque AWS rechaza la clave. Es lo
#     esperado y la razón de usar dos herramientas (docs/05).
#   - deploy-smoke: SKIPPED.
#
# El secreto solo existe en la rama demo/secreto-falso, nunca en main.
# Para revertir: bash docs/demo/99-limpieza.sh
# =============================================================================
set -euo pipefail

RAMA="demo/secreto-falso"
# shellcheck source=docs/demo/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

comprobar_punto_de_partida
crear_rama "$RAMA"

echo "==> Creando demo-credentials.env con una clave de AWS FALSA"
# El valor se arma por partes para que ESTE script no contenga el secreto
# literal: así Gitleaks no marca el propio script en main.
prefijo="AKIA"
cuerpo="ZDEMOFAKE7Q2XJ4R"
cat > demo-credentials.env <<EOF
# ARCHIVO DE DEMOSTRACIÓN. Clave FALSA, no válida en AWS.
# Existe solo para comprobar que el pipeline bloquea secretos (docs/12-demo-paso-a-paso.md).
AWS_ACCESS_KEY_ID=${prefijo}${cuerpo}
AWS_REGION=us-east-1
EOF

git add demo-credentials.env
git commit -q -m "demo: añade credencial FALSA para probar el gate de secretos (NO fusionar)"

publicar_rama_y_pr "$RAMA" \
  "DEMO: secreto falso" \
  "Escenario 1 de docs/12-demo-paso-a-paso.md. Contiene una clave de AWS **falsa** (DEMOFAKE). Debe fallar el job **secrets** (Gitleaks) y **deploy-smoke** debe quedar *skipped*. No fusionar."

echo
echo "Qué mirar en el run del PR:"
echo "  - secrets: rojo. En el paso Gitleaks: 'leaks found: 1', RuleID aws-access-token, Secret: REDACTED."
echo "  - TruffleHog: verde (verified_secrets: 0)."
echo "  - deploy-smoke: skipped."
