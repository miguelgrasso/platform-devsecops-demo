# 08. Nexus Repository: artefactos y proxy de dependencias

## Qué es

[Nexus Repository](https://www.sonatype.com/products/sonatype-nexus-repository) es un **repositorio de artefactos**: guarda los binarios que produce el equipo (jars, imágenes, paquetes) y hace de intermediario (*proxy*) hacia los repositorios públicos (Maven Central, npm, Docker Hub).

En este pipeline, el job `nexus` levanta un Nexus **efímero** (vive lo que dura el job) y configura:

| Repositorio | Tipo | Para qué |
|---|---|---|
| `ci-releases` | hosted | Versiones finales. `ALLOW_ONCE`: una versión publicada no se puede sobrescribir. |
| `ci-snapshots` | hosted | Versiones `-SNAPSHOT` (en desarrollo, reemplazables). |
| `maven-central-proxy` | proxy | Caché de Maven Central. Toda dependencia entra por aquí. |
| `ci-group` | group | Una sola URL que busca en los tres anteriores. Es el *mirror* de Maven. |

## Por qué está aquí

- **Trazabilidad:** cada artefacto publicado queda identificado (grupo, nombre, versión, fecha) y se puede saber exactamente qué binario se desplegó.
- **Inmutabilidad:** `ALLOW_ONCE` impide que alguien reemplace un `1.0.0` ya aprobado por otro binario.
- **Control de la cadena de suministro:** si todas las dependencias pasan por un proxy, se pueden auditar, bloquear (por ejemplo, una versión con malware) y no depender de la disponibilidad de internet.
- **Una sola salida a internet:** en una empresa, solo Nexus necesita acceso a Maven Central; los builds no.

**Por qué efímero:** demuestra el flujo completo (configurar, resolver vía proxy, publicar, verificar) sin servidor, sin costo y sin mantenimiento. La contrapartida es que el artefacto **desaparece al terminar el job**. Ver `decisiones.md` para la versión permanente.

## Cómo funciona

1. **Arranque:** `docker run` de `sonatype/nexus3:3.99.0` (fijada por digest) con heap limitado a 1 GB (`INSTALL4J_ADD_VM_PARAMS`). Consumo medido: ~1 GB de RAM. No se usa un *service container* porque hace falta `docker exec` para leer la contraseña inicial.
2. **Configuración** (`scripts/nexus-setup.sh`, todo por API REST):
   1. Espera a `/service/rest/v1/status/writable` (no basta `/status`: responde antes de poder crear repositorios).
   2. Lee `/nexus-data/admin.password` (generada por Nexus) y la cambia por una aleatoria (`openssl rand`), enmascarada con `::add-mask::`.
   3. Acepta la EULA de Community Edition (`/system/eula`): Nexus reciente la exige antes de usarse.
   4. Desactiva el acceso anónimo: sin credenciales no se lee ni se publica.
   5. Crea los cuatro repositorios, solo si no existen (idempotente).
   6. Genera `settings.xml` con `<mirror>` (`mirrorOf *` → `ci-group`) y `<server id="nexus">` con `${env.NEXUS_USER}` / `${env.NEXUS_PASSWORD}`: la contraseña **nunca se escribe en disco**.
3. **Publicación:**

   ```bash
   ./mvnw -B -s "$RUNNER_TEMP/settings-nexus.xml" \
     -Dmaven.repo.local="$RUNNER_TEMP/m2-nexus" \
     -DaltSnapshotDeploymentRepository=nexus::http://localhost:8081/repository/ci-snapshots/ \
     -DaltReleaseDeploymentRepository=nexus::http://localhost:8081/repository/ci-releases/ \
     -DskipTests deploy
   ```

   - `maven.repo.local` vacío y sin caché de `setup-java`: obliga a descargar **todo** a través del proxy. En el log se ve `Downloading from nexus: http://localhost:8081/repository/ci-group/...`.
   - `alt*DeploymentRepository`: el destino se indica desde el pipeline, así el `pom.xml` de otros equipos no necesita `<distributionManagement>`.
4. **Verificación:** con reintentos durante 60 s (el índice de búsqueda de Nexus se actualiza en segundo plano), consulta `/service/rest/v1/search?repository=ci-snapshots` (y `ci-releases`), falla si no hay artefactos y los escribe en el resumen del run.

**Packaging del pom:** `code.quarkus.io` genera `<packaging>quarkus</packaging>`. En Quarkus 4 ese ciclo de vida **no incluye** `install` ni `deploy`, así que `mvn deploy` terminaba en `BUILD SUCCESS` sin publicar nada. Se cambió a `jar` declarando los goals de Quarkus (`build`, `generate-code`, `generate-code-tests`).

## Cómo probarlo

```bash
docker network create nx
docker run -d --name nexus --network nx -p 8081:8081 \
  -e INSTALL4J_ADD_VM_PARAMS="-Xms512m -Xmx1g -XX:MaxDirectMemorySize=1g -Djava.util.prefs.userRoot=/nexus-data/javaprefs" \
  sonatype/nexus3:3.99.0
# Esperar a que exista la contraseña inicial (1-2 min)
until docker exec nexus test -s /nexus-data/admin.password; do sleep 5; done
# Contraseña aleatoria solo para esta sesión (nunca escrita en archivos)
export NEXUS_PASSWORD="$(openssl rand -hex 16)"
NEXUS_INITIAL_PASSWORD="$(docker exec nexus cat /nexus-data/admin.password)" \
NEXUS_ADMIN_PASSWORD="$NEXUS_PASSWORD" SETTINGS_OUT=./target/settings-nexus.xml \
  bash scripts/nexus-setup.sh

NEXUS_USER=admin ./mvnw -B -s target/settings-nexus.xml \
  -Dmaven.repo.local=/tmp/m2-nexus \
  -DaltSnapshotDeploymentRepository=nexus::http://localhost:8081/repository/ci-snapshots/ \
  -DskipTests deploy

curl -u "admin:$NEXUS_PASSWORD" "http://localhost:8081/service/rest/v1/search?repository=ci-snapshots"
# Interfaz web: http://localhost:8081 (usuario admin, contraseña: echo "$NEXUS_PASSWORD")
docker rm -f nexus && docker network rm nx
```

Resultado medido en local: `Using alternate deployment repository nexus::.../ci-snapshots/`, `Uploaded to nexus: .../secure-api-1.0.0-<fecha>-1.jar`, `BUILD SUCCESS`, y la búsqueda devuelve `com.example:secure-api:1.0.0-<fecha>-1`. Ejecutar el script dos veces no falla (idempotente).

## Errores comunes

| Síntoma | Causa | Solución |
|---|---|---|
| "Verificar artefacto publicado" falla aunque `mvn deploy` pasó | El índice de búsqueda de Nexus se actualiza de forma asíncrona; justo después del deploy la búsqueda sale vacía. Ocurrió en el primer run real en CI. | Reintentar la búsqueda unos segundos (ya hecho: hasta 12 intentos cada 5 s). |
| `mvn deploy` en verde pero nada publicado | `<packaging>quarkus</packaging>` en Quarkus 4. | Usar `jar` con los goals de Quarkus (ya hecho). |
| `401 Unauthorized` al descargar dependencias | El acceso anónimo está desactivado y faltan credenciales. | Ejecutar Maven con `NEXUS_USER` y `NEXUS_PASSWORD` en el entorno. |
| `Not authorized` justo después de cambiar la contraseña | Se usó la inicial en vez de la nueva. | El script prueba primero la nueva (idempotente). |
| `400 Repository does not allow updating assets` | Publicar dos veces la misma versión final en `ci-releases` (`ALLOW_ONCE`). | Es intencionado. Subir la versión. |
| Nexus no arranca o el job se queda sin memoria | Heap por defecto ~2,7 GB. | Mantener `-Xmx1g`. |
| `Plugin not found ... .url=http://...` al probar en PowerShell | PowerShell parte `-Dclave.con.puntos=valor`. | Poner el argumento entre comillas simples. |
| Las dependencias no pasan por Nexus | Caché en `~/.m2`. | `-Dmaven.repo.local` a una carpeta vacía. |
| El wrapper descarga Maven de `repo.maven.apache.org` | `mvnw` descarga su distribución antes de leer `settings.xml`. | Esperado. Para forzarlo vía Nexus, cambiar `distributionUrl` en `.mvn/wrapper/maven-wrapper.properties`. |
