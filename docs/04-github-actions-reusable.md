# 04. GitHub Actions: el pipeline reutilizable

## Qué es

`.github/workflows/secure-pipeline.yml` es un **reusable workflow**: un workflow que no se dispara solo (`on: workflow_call`) y que otros workflows invocan con `uses:`, como si llamaran a una función.

`.github/workflows/ci.yml` es el **consumidor**: el workflow que sí se dispara (push a `main` y PRs) y que solo llama al reutilizable. Son 6 líneas de YAML:

```yaml
on: { push: { branches: [main] }, pull_request: {} }
permissions: { contents: read, security-events: write }
jobs:
  ci:
    uses: ./.github/workflows/secure-pipeline.yml
    with: { image-name: secure-api, java-version: "21" }
```

Otro repositorio usaría `uses: miguelgrasso/platform-devsecops-demo/.github/workflows/secure-pipeline.yml@main` (o un tag, ver Errores comunes).

## Por qué está aquí

- **Un estándar, muchos equipos.** Si cada equipo copia y pega su pipeline, cada copia envejece distinto. Con un reusable, todos ejecutan los mismos controles y una mejora (una herramienta nueva, una versión parcheada) llega a todos a la vez.
- **El equipo no necesita saber de seguridad para estar protegido.** Escribe 6 líneas y obtiene detección de secretos, SAST, escaneo de imagen e IaC, y un despliegue de prueba.
- **Los gates se aplican igual para todos.** Nadie puede "olvidarse" de un control.

## Cómo funciona

### Entradas (`inputs`)

| Input | Obligatorio | Por defecto | Uso |
|---|---|---|---|
| `image-name` | sí | | Nombre de la imagen (`<image-name>:ci`), del namespace, del Deployment y del Service. |
| `java-version` | no | `"21"` | JDK de `setup-java`. |
| `pipeline-ref` | no | `"main"` | Versión de los scripts del pipeline. Avanzado. |

### Jobs y dependencias

```mermaid
flowchart LR
  test --> build-scan
  secrets --> deploy-smoke
  sast --> deploy-smoke
  build-scan --> deploy-smoke
  iac-validate --> deploy-smoke
  nexus --> deploy-smoke
  deploy-smoke --> report
  test & secrets & sast & nexus & build-scan & iac-validate --> report
```

| Job | Qué hace | Gate | Duración medida/estimada |
|---|---|---|---|
| `test` | `./mvnw verify` | | ~1 min |
| `secrets` | Gitleaks + TruffleHog sobre todo el historial | **sí** | < 1 min |
| `sast` | CodeQL + SonarQube (service container) con Quality Gate | **sí** | 3 a 5 min (el más lento) |
| `nexus` | Nexus efímero, dependencias vía proxy, `mvn deploy` | | 3 a 4 min |
| `build-scan` | `docker build` + Trivy (HIGH/CRITICAL rompen) | **sí** | 2 a 3 min |
| `iac-validate` | `terraform fmt/validate` + Trivy config | | ~1 min |
| `deploy-smoke` | kind + `kubectl apply -k` + `rollout status` + `/health` | | ~2 min |
| `report` | Tabla resumen en el *job summary* | | < 30 s |

Todos los jobs sin `needs` arrancan **en paralelo**, en máquinas distintas. El tiempo total es el del camino más largo (`sast` → `deploy-smoke` → `report`), unos 7 a 9 minutos. Las duraciones de SonarQube (arranque 96 s) y Nexus se midieron en local; el resto se confirma en la primera ejecución real.

**Cómo se implementa un gate:** con `needs`. `deploy-smoke` declara `needs: [secrets, sast, build-scan, iac-validate, nexus]`. Si cualquiera falla, GitHub marca `deploy-smoke` como *skipped* y no se despliega. `report` usa `if: always()` para ejecutarse igualmente.

### Permisos (mínimo privilegio)

- Nivel workflow: `permissions: contents: read`. Ningún job puede escribir en el repo, crear releases ni comentar PRs.
- Solo `sast` añade `security-events: write`, para subir el SARIF de CodeQL a *Security > Code scanning*.
- **Regla de GitHub:** un reusable no puede tener más permisos que los que le da quien lo llama. Por eso `ci.yml` concede `security-events: write`.
- Todos los `checkout` usan `persist-credentials: false`: el token no queda en `.git/config`, donde un paso posterior podría leerlo.

### Versiones fijadas

| Qué | Cómo se fija | Por qué |
|---|---|---|
| Actions de GitHub (`actions/*`, `github/codeql-action`) | Tag mayor (`@v7`) | Mantenidas por GitHub; Dependabot propone subirlas. |
| Actions de terceros (`helm/kind-action`) | SHA completo + comentario con la versión | Un tag se puede mover; un SHA no. |
| Herramientas (Gitleaks, TruffleHog, Trivy, Nexus, SonarQube, nodo kind) | Imagen Docker por `@sha256:` | Inmutable. Evita depender de actions de terceros. |
| Escáner de Sonar para Maven | Versión exacta en `SONAR_MAVEN_PLUGIN` | Sin versión, Maven tomaría la última. |

### Scripts del pipeline (`.pipeline/`)

El repositorio que llama al pipeline no tiene por qué contener los scripts (`scripts/*.sh`, `*.py`). Por eso los jobs hacen un segundo `checkout` del repositorio del pipeline en `.pipeline/`:

```yaml
ref: ${{ github.repository == env.PIPELINE_REPO && github.sha || inputs.pipeline-ref }}
```

- En este mismo repo, usa el commit en curso: un PR que modifica un script se prueba con su propia versión.
- Desde otro repo, usa `pipeline-ref` (por defecto `main`).

### Contrato con el repositorio consumidor

| Requisito | Motivo |
|---|---|
| `pom.xml` y `mvnw` en la raíz | `test`, `sast` y `nexus` ejecutan `./mvnw`. |
| `Dockerfile` en la raíz | `build-scan` ejecuta `docker build .`. |
| `k8s/kustomization.yaml`; namespace, Deployment y Service llamados `<image-name>`, con puerto llamado `http` y endpoint `/health` | `smoke-test.sh` aplica con `-k` y consulta `/health`. |
| Imagen en el Deployment `<image-name>:ci` con `imagePullPolicy: IfNotPresent` | Es el nombre con que se carga en kind. |
| `terraform/` opcional | Si no existe, los pasos de Terraform se omiten (`hashFiles`). |
| No necesita `<distributionManagement>` en el pom | `nexus` pasa el destino con `-DaltSnapshotDeploymentRepository`. |

### Resumen final (`scripts/report.py`)

El job `report` descarga los artifacts `reports-*` y ejecuta `scripts/report.py`, que:

- Lee los SARIF (CodeQL, Gitleaks) y los JSON de Trivy (`trivy-image.json`, `trivy-config.json`).
- Cuenta hallazgos por severidad. En SARIF usa `security-severity` (CVSS) si la regla lo trae (CodeQL lo trae en `tool.extensions[].rules`); si no, usa `level` (`error` → HIGH, `warning` → MEDIUM, `note` → LOW).
- Escribe en `$GITHUB_STEP_SUMMARY` una tabla de estado de los jobs y otra de hallazgos.
- Tolera archivos ausentes, vacíos o corruptos (avisa, no rompe) y siempre termina con 0: informa, no decide.

`scripts/sarif_gate.py` reutiliza la misma lógica para convertir el SARIF de CodeQL en un gate (sale con 1 si hay HIGH o CRITICAL).

## Cómo probarlo

1. Haz push a `main` o abre un PR. En la pestaña **Actions** aparece el run de `ci.yml` con los 8 jobs.
2. Abre el run: arriba se ve el grafo de jobs; abajo, el **resumen** con las tablas de `report` y la sección de Nexus.
3. Localmente:

   ```bash
   # Sintaxis de los workflows (incluye shellcheck de los bloques run:)
   docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint:1.7.12
   # Tests del script de resumen y del gate SARIF
   python3 -m unittest discover -s scripts -p "test_*.py" -v
   # Resumen sobre una carpeta de reportes
   python3 scripts/report.py ruta/a/reportes --job secrets=failure
   ```

## Errores comunes

| Síntoma | Causa | Solución |
|---|---|---|
| `The nested job 'sast' is requesting 'security-events: write', but is only allowed 'none'` | El consumidor no concede ese permiso. | Añadir `security-events: write` en el `permissions` del consumidor. |
| `Resource not accessible by integration` al subir el SARIF en un PR desde un **fork** | GitHub degrada los permisos del token en PRs de forks. | Esperado. El análisis corre; solo falla la subida. Usar ramas del mismo repo para la demo. |
| `CodeQL analyses from advanced configurations cannot be processed when the default setup is enabled` | En *Settings > Code security* está activado el *default setup* de CodeQL. | Desactivar el *default setup*: este repo usa configuración avanzada (el workflow). |
| El consumidor usa `@main` y un cambio en el pipeline le rompe el build | `main` cambia. | Publicar tags (`v1`, `v1.2.0`) en el repo del pipeline y usar `@v1` y `pipeline-ref: v1`. |
| `deploy-smoke` aparece *skipped* | Falló un gate (o `iac-validate`/`nexus`). | Es el comportamiento deseado. Mirar qué job está en rojo. |
| `report` muestra "No se encontraron reportes" | Los jobs fallaron antes de generar reportes. | Ver el log del job fallido. |
| Un job tarda mucho la primera vez | Descarga de imágenes y de la base de Trivy. | Normal; las siguientes ejecuciones usan caché de Maven. |
