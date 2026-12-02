#!/usr/bin/env bash
# =============================================================================
# trivy.sh: ejecuta Trivy desde su imagen oficial, fijada por digest.
#
# Por qué una imagen y no una GitHub Action de Trivy: las actions de terceros
# se resuelven por tag, y un tag puede reapuntarse a código malicioso (ya
# ocurrió con actions populares, p. ej. tj-actions/changed-files en 2025).
# Una imagen fijada por digest es inmutable: si alguien la cambia, el digest
# ya no coincide y Docker no la descarga.
#
# Uso: igual que el binario de Trivy.
#   scripts/trivy.sh image --severity HIGH,CRITICAL secure-api:ci
#   scripts/trivy.sh config k8s/
#
# Monta:
#   - El socket de Docker, para escanear imágenes locales sin subirlas.
#   - El directorio actual en /work (y trabaja ahí), para leer archivos y
#     escribir reportes con rutas relativas. Así Trivy encuentra también
#     .trivyignore en la raíz del repositorio.
#   - Una caché de la base de vulnerabilidades, para descargarla una sola vez
#     por job aunque Trivy se ejecute varias veces.
# =============================================================================
set -euo pipefail

TRIVY_IMAGE="${TRIVY_IMAGE:-aquasec/trivy:0.77.0@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36}"
CACHE_DIR="${TRIVY_CACHE_DIR:-$HOME/.cache/trivy}"
mkdir -p "$CACHE_DIR"

exec docker run --rm \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -v "$CACHE_DIR:/root/.cache/trivy" \
  -v "$PWD:/work" -w /work \
  "$TRIVY_IMAGE" "$@"
