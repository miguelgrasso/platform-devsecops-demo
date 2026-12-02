# 03. Docker: imagen endurecida

## Qué es

El `Dockerfile` en la raíz construye la imagen de la API en dos etapas (multi-stage). El resultado es una imagen basada en `eclipse-temurin:21-jre-alpine` que contiene solo el JRE y la aplicación compilada, y que se ejecuta con un usuario sin privilegios.

`.dockerignore` excluye del contexto de build todo lo que no hace falta (`.git`, `docs`, `terraform`, etc.).

## Por qué está aquí

La imagen es lo que realmente se despliega. Cada paquete que contiene es una posible vulnerabilidad y cada privilegio que tiene es un posible abuso. Endurecerla reduce dos cosas:

- **Superficie de ataque:** menos paquetes significa menos CVEs y menos herramientas para un atacante.
- **Impacto de una intrusión:** sin root, sin gestor de paquetes y sin permiso de escritura sobre la aplicación, un atacante que tome el proceso tiene poco margen.

## Cómo funciona

| Medida | Dónde | Motivo |
|---|---|---|
| Multi-stage | `FROM ... AS build` y `FROM ... AS runtime` | Maven, el JDK y el código fuente se quedan en la etapa de build y no llegan a la imagen final. |
| Base fijada por digest | `@sha256:...` en cada `FROM` | Un tag puede apuntar a otra imagen mañana; el digest es inmutable. Dependabot propone el digest nuevo. |
| JRE sobre Alpine | etapa `runtime` | Menos paquetes que una imagen Debian completa. |
| `apk upgrade` | etapa `runtime` | Aplica parches publicados después de la imagen base. Sin esto, Trivy encontraba 9 HIGH en openssl y busybox. |
| Sin gestor de paquetes | `apk del apk-tools` | En ejecución no se instala nada. |
| Usuario no root con UID numérico | `adduser -u 10001`, `USER 10001` | Kubernetes solo puede validar `runAsNonRoot` si el UID es numérico. |
| Aplicación de solo lectura para el usuario | `COPY --chown=root:root --chmod=0755` | El proceso no puede modificar su propio código. |
| Cache de dependencias | `COPY pom.xml` antes de `COPY src` | Si solo cambia el código, no se vuelven a descargar dependencias. |
| `HEALTHCHECK` | con `wget` de BusyBox | Ya viene en Alpine; no se instala `curl` solo para esto. |
| `exec java` | `ENTRYPOINT` | La JVM recibe `SIGTERM` directamente y se apaga ordenadamente. |
| Memoria según el contenedor | `-XX:MaxRAMPercentage=75.0` | La JVM respeta `limits.memory` de Kubernetes. |

**Compromiso aceptado:** la imagen conserva `busybox` (y con él `sh` y `wget`). Se necesita para el `HEALTHCHECK` y para expandir `JAVA_OPTS`. Una alternativa más estricta es una imagen *distroless* sin shell, a costa de no tener `HEALTHCHECK` de Docker (Kubernetes no lo usa; usa sus propias probes). Ver `decisiones.md`.

## Cómo probarlo

```bash
docker build -t secure-api:local .

# Ejecutar con las mismas restricciones que tendrá en Kubernetes
docker run -d --name sa -p 18080:8080 \
  --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges \
  secure-api:local

docker exec sa id                    # uid=10001(app) gid=10001(app)
curl -s localhost:18080/health       # {"status":"UP"}
docker inspect sa --format '{{.State.Health.Status}}'   # healthy (tras ~20 s)
docker run --rm --entrypoint sh secure-api:local -c 'which apk || echo "sin apk"'
docker rm -f sa

# Escaneo como en el pipeline (debe terminar con código 0)
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock aquasec/trivy:0.77.0 \
  image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 secure-api:local
```

## Errores comunes

| Síntoma | Causa | Solución |
|---|---|---|
| Trivy encuentra HIGH en paquetes de Alpine que no tocamos | Parches publicados después de la imagen base. | Ya mitigado con `apk upgrade`. A medio plazo, aceptar el PR de Dependabot que sube el digest. |
| `container has runAsNonRoot and image has non-numeric user` en Kubernetes | `USER app` en lugar de `USER 10001`. | Usar el UID numérico. |
| `Read-only file system` al arrancar | La JVM o Quarkus intenta escribir fuera de `/tmp`. | Montar `/tmp` escribible (`--tmpfs /tmp` en Docker, `emptyDir` en Kubernetes). |
| El contenedor queda `unhealthy` | La app no escucha en `0.0.0.0` o tarda más de `start-period`. | Revisar `application.properties` y `docker logs`. |
| Build lento en cada cambio | Se copió `src` antes que `pom.xml`. | Mantener el orden actual de `COPY`. |
| El digest fijado ya no existe | Raro, pero puede pasar si el publicador lo retira. | Obtener el actual con `docker buildx imagetools inspect <imagen:tag>`. |
