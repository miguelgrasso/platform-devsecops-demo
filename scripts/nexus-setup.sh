#!/usr/bin/env bash
# =============================================================================
# nexus-setup.sh: configura un Nexus Repository recién arrancado, por API REST.
#
# Qué deja configurado:
#   - Contraseña de admin cambiada por una aleatoria (la inicial es temporal).
#   - EULA aceptada (Nexus Community Edition la exige antes de usarse).
#   - Acceso anónimo desactivado: todo requiere credenciales.
#   - Repositorios Maven:
#       ci-releases   hosted  (versiones finales, no se sobrescriben)
#       ci-snapshots  hosted  (versiones -SNAPSHOT)
#       maven-central-proxy   proxy   (caché de Maven Central)
#       ci-group      group   (une los tres en una sola URL)
#   - Un settings.xml para Maven que usa el grupo como mirror. Las credenciales
#     NO se escriben en el archivo: se leen de variables de entorno.
#
# Por qué por script y no a mano en la interfaz web: el Nexus del pipeline es
# efímero (vive lo que dura el job). Configurarlo por código lo hace
# reproducible, revisable en un PR y sin pasos manuales.
#
# Variables de entorno:
#   NEXUS_URL               (por defecto http://localhost:8081)
#   NEXUS_INITIAL_PASSWORD  contraseña inicial (/nexus-data/admin.password)
#   NEXUS_ADMIN_PASSWORD    contraseña nueva; obligatoria
#   SETTINGS_OUT            dónde escribir settings.xml (por defecto ./settings-nexus.xml)
#   WAIT_SECONDS            espera máxima al arranque (por defecto 300)
#
# Requiere: curl y jq (preinstalados en los runners de GitHub).
# =============================================================================
set -euo pipefail

NEXUS_URL="${NEXUS_URL:-http://localhost:8081}"
SETTINGS_OUT="${SETTINGS_OUT:-./settings-nexus.xml}"
WAIT_SECONDS="${WAIT_SECONDS:-300}"
: "${NEXUS_INITIAL_PASSWORD:?Falta NEXUS_INITIAL_PASSWORD}"
: "${NEXUS_ADMIN_PASSWORD:?Falta NEXUS_ADMIN_PASSWORD}"

API="$NEXUS_URL/service/rest/v1"

# ---------------------------------------------------------------------------
# 1. Esperar a que Nexus acepte escrituras.
#    /status/writable devuelve 200 solo cuando terminó de arrancar del todo;
#    /status (sin "writable") responde antes y provocaría errores al crear repos.
# ---------------------------------------------------------------------------
echo "==> Esperando a Nexus en $NEXUS_URL (máx. ${WAIT_SECONDS}s)"
inicio=$SECONDS
until curl -fsS -o /dev/null "$API/status/writable"; do
  if (( SECONDS - inicio > WAIT_SECONDS )); then
    echo "ERROR: Nexus no arrancó en ${WAIT_SECONDS}s" >&2
    exit 1
  fi
  sleep 5
done
echo "    listo en $((SECONDS - inicio))s"

# Función auxiliar: llamada autenticada a la API que falla si el código HTTP
# no es 2xx. --fail-with-body muestra el mensaje de error de Nexus.
api() {
  local metodo="$1" ruta="$2"; shift 2
  curl -sS --fail-with-body -u "admin:$PASSWORD" -X "$metodo" "$API$ruta" "$@"
}

# ---------------------------------------------------------------------------
# 2. Cambiar la contraseña inicial.
#    Si el script se ejecuta dos veces, la inicial ya no sirve: se prueba
#    primero la nueva para que el script sea idempotente.
# ---------------------------------------------------------------------------
if curl -fs -o /dev/null -u "admin:$NEXUS_ADMIN_PASSWORD" "$API/status/check"; then
  echo "==> La contraseña de admin ya estaba cambiada"
  PASSWORD="$NEXUS_ADMIN_PASSWORD"
else
  echo "==> Cambiando la contraseña inicial de admin"
  PASSWORD="$NEXUS_INITIAL_PASSWORD"
  api PUT /security/users/admin/change-password -H 'Content-Type: text/plain' \
    --data-raw "$NEXUS_ADMIN_PASSWORD" >/dev/null
  PASSWORD="$NEXUS_ADMIN_PASSWORD"
fi

# ---------------------------------------------------------------------------
# 3. Aceptar la EULA. Nexus devuelve el texto del aviso y exige que se le
#    reenvíe con "accepted": true. Versiones antiguas no tienen este endpoint.
# ---------------------------------------------------------------------------
if eula="$(api GET /system/eula 2>/dev/null)"; then
  if [[ "$(jq -r '.accepted' <<<"$eula")" != "true" ]]; then
    echo "==> Aceptando la EULA de Nexus Community Edition"
    jq '.accepted = true' <<<"$eula" | api POST /system/eula -H 'Content-Type: application/json' -d @- >/dev/null
  fi
fi

# ---------------------------------------------------------------------------
# 4. Desactivar el acceso anónimo: sin credenciales no se lee ni se publica.
# ---------------------------------------------------------------------------
echo "==> Desactivando acceso anónimo"
api PUT /security/anonymous -H 'Content-Type: application/json' \
  -d '{"enabled": false, "userId": "anonymous", "realmName": "NexusAuthorizingRealm"}' >/dev/null

# ---------------------------------------------------------------------------
# 5. Crear repositorios (solo si no existen, para ser idempotente).
# ---------------------------------------------------------------------------
crear_repo() {
  local nombre="$1" tipo="$2" cuerpo="$3"
  if api GET "/repositories/$nombre" >/dev/null 2>&1; then
    echo "    $nombre ya existe"
  else
    api POST "/repositories/maven/$tipo" -H 'Content-Type: application/json' -d "$cuerpo" >/dev/null
    echo "    $nombre creado ($tipo)"
  fi
}

echo "==> Creando repositorios Maven"

# Hosted de releases: writePolicy ALLOW_ONCE impide sobrescribir una versión
# ya publicada (un "1.0.0" es siempre el mismo binario: trazabilidad).
crear_repo ci-releases hosted '{
  "name": "ci-releases", "online": true,
  "storage": {"blobStoreName": "default", "strictContentTypeValidation": true, "writePolicy": "ALLOW_ONCE"},
  "maven": {"versionPolicy": "RELEASE", "layoutPolicy": "STRICT"}
}'

# Hosted de snapshots: las -SNAPSHOT sí se reemplazan, por definición.
crear_repo ci-snapshots hosted '{
  "name": "ci-snapshots", "online": true,
  "storage": {"blobStoreName": "default", "strictContentTypeValidation": true, "writePolicy": "ALLOW"},
  "maven": {"versionPolicy": "SNAPSHOT", "layoutPolicy": "STRICT"}
}'

# Proxy de Maven Central: Maven descarga las dependencias a través de Nexus.
# Así hay un único punto de salida controlado (y auditable) hacia internet.
crear_repo maven-central-proxy proxy '{
  "name": "maven-central-proxy", "online": true,
  "storage": {"blobStoreName": "default", "strictContentTypeValidation": true},
  "proxy": {"remoteUrl": "https://repo1.maven.org/maven2/", "contentMaxAge": 1440, "metadataMaxAge": 1440},
  "negativeCache": {"enabled": true, "timeToLive": 1440},
  "httpClient": {"blocked": false, "autoBlock": true},
  "maven": {"versionPolicy": "RELEASE", "layoutPolicy": "PERMISSIVE"}
}'

# Grupo: una sola URL que busca en los hosted y, si no está, en el proxy.
crear_repo ci-group group '{
  "name": "ci-group", "online": true,
  "storage": {"blobStoreName": "default", "strictContentTypeValidation": true},
  "group": {"memberNames": ["ci-releases", "ci-snapshots", "maven-central-proxy"]}
}'

# ---------------------------------------------------------------------------
# 6. settings.xml para Maven.
#    - <mirror> con mirrorOf "*": TODA descarga pasa por el grupo de Nexus.
#    - <server> con las credenciales como ${env.X}: Maven las lee del entorno
#      en el momento, y la contraseña nunca queda escrita en disco.
#    - El id "nexus" debe coincidir en mirror, server y distributionManagement.
# ---------------------------------------------------------------------------
echo "==> Escribiendo $SETTINGS_OUT"
cat >"$SETTINGS_OUT" <<EOF
<settings xmlns="http://maven.apache.org/SETTINGS/1.0.0">
  <servers>
    <server>
      <id>nexus</id>
      <username>\${env.NEXUS_USER}</username>
      <password>\${env.NEXUS_PASSWORD}</password>
    </server>
  </servers>
  <mirrors>
    <mirror>
      <id>nexus</id>
      <mirrorOf>*</mirrorOf>
      <url>$NEXUS_URL/repository/ci-group/</url>
    </mirror>
  </mirrors>
</settings>
EOF

echo "==> Nexus configurado"
