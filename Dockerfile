# syntax=docker/dockerfile:1
# =============================================================================
# Dockerfile endurecido de la API.
#
# Dos etapas (multi-stage):
#   1. "build":   tiene JDK y Maven para compilar. Pesa ~500 MB y nunca se publica.
#   2. "runtime": solo JRE y la aplicación compilada. Es lo que se escanea y despliega.
# Por qué: todo lo que viaja a producción es superficie de ataque. Compiladores,
# Maven y el código fuente no hacen falta para ejecutar, así que se quedan fuera.
#
# Las imágenes base se fijan por DIGEST (sha256) además del tag. El tag puede
# moverse a otra imagen sin aviso; el digest no. Dependabot (ecosistema docker)
# abre un PR cuando hay un digest nuevo, así no se queda desactualizado.
# =============================================================================

# ---------- Etapa 1: compilación ----------
FROM maven:3.10.0-eclipse-temurin-27@sha256:a83dca2f65c72ace081f55a63231adbd6d88741caa4fdc68f7d5c9e450d1070c AS build
WORKDIR /src

# Primero solo el pom.xml: Docker cachea esta capa y no vuelve a descargar
# dependencias mientras el pom no cambie (builds más rápidos).
COPY pom.xml .
RUN mvn -B -q dependency:go-offline

# Después el código. -DskipTests porque los tests ya corrieron en el job "test"
# del pipeline; repetirlos aquí solo alarga el build.
COPY src ./src
RUN mvn -B -q package -DskipTests

# ---------- Etapa 2: ejecución ----------
# JRE (no JDK) sobre Alpine: imagen pequeña con pocos paquetes, lo que reduce
# el número de CVEs que Trivy puede encontrar.
FROM eclipse-temurin:21-jre-alpine@sha256:5d7689f47d670aca766b9503a70bccc2d73b4eb9221ae8f714ae958313c4ce70 AS runtime

# Un solo RUN (una sola capa) que:
#  1. apk upgrade: aplica parches de seguridad publicados después de que se
#     construyó la imagen base. Sin esto, Trivy encuentra CVEs HIGH en openssl
#     o busybox que ya tienen solución, y el gate rompe el pipeline.
#  2. Crea un usuario sin privilegios con UID numérico fijo (10001).
#     Por qué numérico: Kubernetes, con runAsNonRoot, solo puede comprobar que
#     el usuario no es root si el UID es un número; con un nombre no puede.
#  3. Elimina el gestor de paquetes (apk-tools): en ejecución no se instala
#     nada, y un atacante dentro del contenedor no podrá instalar herramientas.
RUN apk upgrade --no-cache \
 && addgroup -S -g 10001 app \
 && adduser -S -D -H -u 10001 -G app app \
 && apk del --no-cache apk-tools

WORKDIR /app

# Se copia solo el resultado de Quarkus, con dueño root y sin permiso de
# escritura para "app": aunque alguien tome el proceso, no puede modificar
# el código de la aplicación.
COPY --from=build --chown=root:root --chmod=0755 /src/target/quarkus-app/ /app/

# A partir de aquí todo se ejecuta sin privilegios.
USER 10001

EXPOSE 8080

# Opciones de la JVM:
#  - MaxRAMPercentage: usa como máximo el 75% de la memoria del contenedor,
#    así respeta el "limits.memory" de Kubernetes sin cálculos manuales.
#  - java.io.tmpdir=/tmp: en Kubernetes /tmp es el único lugar escribible
#    (readOnlyRootFilesystem), montado como emptyDir.
ENV JAVA_OPTS="-XX:MaxRAMPercentage=75.0 -Djava.io.tmpdir=/tmp"

# HEALTHCHECK con wget de BusyBox, que ya trae Alpine: no se instala curl ni
# otra herramienta extra solo para esto. Docker marca el contenedor "unhealthy"
# si /health no responde. (Kubernetes ignora HEALTHCHECK y usa sus probes.)
HEALTHCHECK --interval=15s --timeout=3s --start-period=20s --retries=3 \
  CMD wget -q --spider http://127.0.0.1:8080/health || exit 1

# Forma "exec" (JSON) con sh -c solo para expandir JAVA_OPTS. "exec" sustituye
# al shell por la JVM, de modo que la JVM recibe directamente SIGTERM y se
# apaga ordenadamente cuando Kubernetes detiene el pod.
ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar /app/quarkus-run.jar"]