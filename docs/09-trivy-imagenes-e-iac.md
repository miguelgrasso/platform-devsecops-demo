# 09. Trivy: escaneo de imágenes y de IaC

## Qué es

[Trivy](https://trivy.dev/) es un escáner de seguridad de código abierto (Aqua Security). Aquí se usa en dos modos:

| Modo | Job | Qué escanea | Qué encuentra |
|---|---|---|---|
| `trivy image` | `build-scan` | La imagen Docker construida | CVEs en paquetes del sistema operativo (Alpine: openssl, busybox...) y en librerías Java dentro de la imagen (jars de `quarkus-app/lib`). |
| `trivy config` | `iac-validate` | `terraform/`, `k8s/` y `Dockerfile` | Malas configuraciones: contenedor como root, sin límites de recursos, rol IAM con `*`, registro sin cifrado... |

Se ejecuta desde su imagen oficial fijada por digest, mediante `scripts/trivy.sh`.

## Por qué está aquí

- **Se escanea lo que se despliega.** El `pom.xml` no dice qué versión de openssl trae la imagen base, ni qué dependencias transitivas acabaron dentro. La imagen sí. Por eso el gate de dependencias vulnerables es Trivy sobre la imagen.
- **La configuración también es código.** Un `privileged: true` en un manifiesto es una vulnerabilidad aunque el código de la aplicación sea perfecto.
- **Gate objetivo:** HIGH y CRITICAL con parche disponible rompen el pipeline. Criterio simple y explicable.

## Cómo funciona

### `build-scan`

```bash
docker build -t secure-api:ci .
# 1) Reporte completo para el resumen (no falla)
scripts/trivy.sh image --scanners vuln --exit-code 0 --format json --output reports/trivy-image.json secure-api:ci
# 2) Gate
scripts/trivy.sh image --scanners vuln --skip-db-update --skip-java-db-update \
  --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 --format table secure-api:ci
# 3) La imagen aprobada pasa a deploy-smoke como artifact
docker save secure-api:ci | gzip > image.tar.gz
```

- `--ignore-unfixed`: no bloquea por CVEs **sin parche publicado**; el equipo no puede hacer nada con ellos salvo cambiar de imagen base. Siguen apareciendo en el reporte JSON y en la tabla del resumen.
- `--skip-db-update` en el gate: reutiliza la base descargada en el paso anterior (misma caché), así ambos pasos evalúan con los mismos datos.
- Se despliega **la misma imagen** que se escaneó (`docker save` → artifact → `kind load`), no una reconstruida.

**Hallazgo real durante la implementación:** la primera versión de la imagen tenía 9 HIGH (openssl y busybox de Alpine 3.24, con parche disponible). Se corrigió con `apk upgrade` en el Dockerfile. Ver `03-docker.md`.

### `iac-validate`

```bash
scripts/trivy.sh config --skip-dirs .pipeline --exit-code 0 --format json --output reports/trivy-config.json .
scripts/trivy.sh config --skip-dirs .pipeline --severity HIGH,CRITICAL --exit-code 1 .
```

Resultado actual (medido): 0 fallos. `Dockerfile` 27 comprobaciones superadas, `deployment.yaml` 98, `namespace.yaml` 61, `service.yaml` 62, `terraform` 56. El único hallazgo inicial (LOW, `KSV-0110`, recursos en el namespace `default`) se resolvió con `k8s/namespace.yaml`.

### Excepciones (`.trivyignore`)

Trivy lee `.trivyignore` de la raíz. Una excepción debe llevar **motivo, responsable y fecha de revisión**:

```text
# CVE-2026-00000: solo afecta al cliente LDAP, que la API no usa.
# Responsable: equipo-plataforma. Revisar: 2027-03-01
CVE-2026-00000
```

Ver `preguntas-frecuentes.md` (cómo silenciar un falso positivo).

## Cómo probarlo

```bash
docker build -t secure-api:ci .
bash scripts/trivy.sh image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 secure-api:ci   # código 0
bash scripts/trivy.sh config --severity HIGH,CRITICAL --exit-code 1 .                                # código 0
```

En Windows con Git Bash, antepón `MSYS_NO_PATHCONV=1` para que no reescriba `/var/run/docker.sock`.

Para ver el gate romperse: escenario 2 de la demo (`docs/demo/02-dependencia-vulnerable.sh`), que añade una librería con CVE CRITICAL conocido. Para el modo config: cambia `allowPrivilegeEscalation: false` a `true` en `k8s/deployment.yaml`.

## Errores comunes

| Síntoma | Causa | Solución |
|---|---|---|
| El gate falla en `main` sin haber cambiado nada | Se publicó un CVE nuevo con parche para un paquete de la imagen base. | Es Trivy haciendo su trabajo. Aceptar el PR de Dependabot de la imagen base o reconstruir (`apk upgrade` toma el parche). |
| `TOOMANYREQUESTS` al descargar la base de datos | Límite de descargas del registro de la base de Trivy. | Reintentar el job; la caché local evita descargas repetidas en el mismo job. |
| `unable to find the specified image` | Nombre o tag distinto al construido. | Usar el mismo `<image-name>:ci`. |
| Trivy escanea los scripts de `.pipeline/` | Falta `--skip-dirs .pipeline`. | Mantener la opción. |
| `Cannot connect to the Docker daemon` en Git Bash | Conversión de rutas MSYS. | `MSYS_NO_PATHCONV=1`. |
| Un CVE aparece en el JSON pero no rompe | Sin parche (`--ignore-unfixed`) o severidad MEDIUM/LOW. | Esperado. Revisarlo en la tabla del resumen. |
