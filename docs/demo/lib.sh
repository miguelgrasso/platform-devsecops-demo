#!/usr/bin/env bash
# =============================================================================
# lib.sh: funciones comunes de los escenarios de demo. No se ejecuta solo;
# lo cargan los demás scripts con "source".
#
# Reglas de seguridad de los scripts de demo:
#   - Nunca modifican main: todo ocurre en ramas demo/*.
#   - Exigen un árbol de trabajo limpio, para no mezclar cambios del usuario.
#   - Piden confirmación antes de publicar (push) o borrar.
# =============================================================================

# Ir a la raíz del repositorio, se ejecute el script desde donde se ejecute.
cd "$(git rev-parse --show-toplevel)" || exit 1

confirmar() {
  local pregunta="$1" respuesta
  # DEMO_YES=1 permite ejecutar sin preguntas (p. ej. en una presentación).
  if [[ "${DEMO_YES:-0}" == "1" ]]; then return 0; fi
  read -r -p "$pregunta [s/N] " respuesta
  [[ "$respuesta" =~ ^[sS]$ ]]
}

comprobar_punto_de_partida() {
  if [[ -n "$(git status --porcelain)" ]]; then
    echo "ERROR: hay cambios sin confirmar. Haz commit o stash antes de la demo." >&2
    exit 1
  fi
  echo "==> Actualizando main"
  git checkout -q main
  git pull -q --ff-only origin main || echo "    (sin conexión con origin; se usa main local)"
}

crear_rama() {
  local rama="$1"
  if git show-ref --quiet "refs/heads/$rama"; then
    echo "ERROR: la rama $rama ya existe. Ejecuta antes: bash docs/demo/99-limpieza.sh" >&2
    exit 1
  fi
  echo "==> Creando rama $rama desde main"
  git checkout -q -b "$rama"
}

# URL web del repositorio a partir del remoto (https o ssh).
url_repo() {
  git remote get-url origin | sed -E 's#^git@github.com:#https://github.com/#; s#\.git$##'
}

publicar_rama_y_pr() {
  local rama="$1" titulo="$2" cuerpo="$3"
  if ! confirmar "¿Publicar la rama $rama en origin y abrir el PR?"; then
    echo "Rama creada solo en local. Para publicarla: git push -u origin $rama"
    git checkout -q main
    return 0
  fi
  git push -q -u origin "$rama"
  if command -v gh >/dev/null 2>&1; then
    # Con GitHub CLI el PR se abre solo.
    gh pr create --base main --head "$rama" --title "$titulo" --body "$cuerpo"
  else
    # Sin gh: GitHub ofrece abrir el PR desde esta URL.
    echo "==> Abre el PR en: $(url_repo)/compare/main...$rama?expand=1"
  fi
  git checkout -q main
}
