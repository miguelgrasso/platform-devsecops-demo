# 02. API Quarkus

## Qué es

Una API REST mínima escrita en Java 21 con [Quarkus](https://quarkus.io/), construida con Maven. Expone dos endpoints:

| Método y ruta | Respuesta | Para qué se usa |
|---|---|---|
| `GET /health` | `{"status":"UP"}` | Docker (`HEALTHCHECK`), Kubernetes (probes) y el smoke test del pipeline. |
| `GET /items` | `[{"id":1,"name":"teclado"}, ...]` (3 elementos fijos) | Ejemplo de endpoint de negocio. |

Archivos:

| Archivo | Contenido |
|---|---|
| `pom.xml` | Dependencias y plugins. Versiones gestionadas por el BOM de Quarkus. |
| `mvnw`, `mvnw.cmd`, `.mvn/wrapper/` | Maven Wrapper: descarga la versión exacta de Maven y verifica su SHA-256. |
| `src/main/java/com/example/secureapi/` | `HealthResource`, `ItemsResource`, `Item`. |
| `src/main/resources/application.properties` | Puerto 8080 y escucha en `0.0.0.0`. |
| `src/test/java/com/example/secureapi/` | 3 tests con JUnit 5 y REST Assured. |

## Por qué está aquí

Es la "carga útil" del pipeline: sin una aplicación real no hay nada que compilar, escanear, empaquetar ni desplegar. Se mantiene deliberadamente pequeña (sin base de datos ni entrada de usuario) para que la atención esté en los **controles de seguridad**, no en la lógica de negocio.

## Cómo funciona

- Quarkus usa JAX-RS (`jakarta.ws.rs`): la anotación `@Path` asocia una clase a una ruta y `@GET` asocia un método al verbo HTTP.
- `quarkus-rest-jackson` convierte automáticamente `Map` y `record` a JSON.
- `@QuarkusTest` arranca la aplicación completa en un puerto de pruebas antes de los tests; REST Assured hace peticiones HTTP reales contra ella. Son tests de contrato: verifican lo que verá el cliente.
- `./mvnw package` genera `target/quarkus-app/`, una estructura de carpetas (no un único jar) que el Dockerfile copia a la imagen.
- El **BOM** (`quarkus-bom`) fija la versión de todas las dependencias de Quarkus a la vez. Por eso las dependencias del `pom.xml` no llevan `<version>`. Dependabot actualiza solo la propiedad `quarkus.platform.version`.

## Cómo probarlo

Con JDK 21 instalado:

```bash
./mvnw verify                 # compila y ejecuta los 3 tests
./mvnw quarkus:dev            # modo desarrollo en http://localhost:8080
curl -s localhost:8080/health # {"status":"UP"}
curl -s localhost:8080/items
```

Sin JDK local, con Docker:

```bash
docker run --rm -v "$PWD:/app" -w /app eclipse-temurin:21-jdk \
  sh -c "apt-get -qq update && apt-get -qq install -y unzip && ./mvnw -B verify"
```

Resultado esperado: `Tests run: 3, Failures: 0` y `BUILD SUCCESS`.

## Errores comunes

| Síntoma | Causa | Solución |
|---|---|---|
| `Failed to validate Maven distribution SHA-256` | El wrapper no encuentra `unzip` y descarga el `.tar.gz`, cuyo hash es distinto del `.zip` declarado en `maven-wrapper.properties`. Pasa en imágenes Docker mínimas. | Instalar `unzip`. En los runners de GitHub ya viene. **No borres** `distributionSha256Sum`: es lo que protege contra una distribución de Maven manipulada. |
| `./mvnw: Permission denied` | El archivo perdió el bit de ejecución (común al copiar desde Windows). | `git update-index --chmod=+x mvnw` y commit. |
| `/bin/sh^M: bad interpreter` | Fin de línea CRLF. | `.gitattributes` fuerza LF; vuelve a hacer checkout. |
| La app arranca pero no responde desde el contenedor | Escucha en `127.0.0.1`. | `quarkus.http.host=0.0.0.0` (ya configurado). |
| `release version 21 not supported` | JDK menor que 21. | Usar JDK 21 o superior. |
