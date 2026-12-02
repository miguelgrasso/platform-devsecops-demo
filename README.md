# platform-devsecops-demo

Repositorio de referencia **DevSecOps**: una API Java (Quarkus) cuyo ciclo de desarrollo seguro (**SSDLC**) está protegido por controles de seguridad automáticos en GitHub Actions. Los controles viven en un **pipeline reutilizable**: otro equipo los obtiene todos con 6 líneas de YAML.

Todo corre en GitHub Actions gratuito: sin cuentas cloud, sin servidores y sin secretos configurados.

```text
API Quarkus → imagen Docker → Git + CI con gates de seguridad → artefacto en Nexus → Kubernetes (kind) → plantilla reutilizable
```

## Flujo

```mermaid
flowchart TB
  dev([Desarrollador]) -->|push / pull request| ci[".github/workflows/ci.yml<br/>(6 líneas)"]
  ci -->|uses| sp[".github/workflows/secure-pipeline.yml<br/>(reutilizable)"]

  sp --> test["test<br/>mvn verify"]
  sp --> secrets["🔒 secrets<br/>Gitleaks + TruffleHog"]
  sp --> sast["🔒 sast<br/>CodeQL + SonarQube"]
  sp --> nexus["nexus<br/>proxy + mvn deploy"]
  sp --> iac["iac-validate<br/>Terraform + Trivy config"]
  test --> build["🔒 build-scan<br/>docker build + Trivy"]

  secrets --> deploy["deploy-smoke<br/>kind + /health"]
  sast --> deploy
  build --> deploy
  iac --> deploy
  nexus --> deploy
  deploy --> report["report<br/>tabla en el job summary"]

  dependabot([Dependabot semanal]) -.->|PRs de actualización| ci
```

🔒 = **gate**: si falla, `deploy-smoke` no se ejecuta y nada inseguro se despliega. `report` se ejecuta siempre.

## Controles

| Control | Herramienta | Fase del SSDLC | Riesgo que mitiga | Gate |
|---|---|---|---|---|
| Detección de secretos por formato | Gitleaks | Codificación | Credenciales subidas al repositorio (incluidas falsas o revocadas) | **Sí** |
| Detección de secretos verificados | TruffleHog `--only-verified` | Codificación | Credenciales **válidas** expuestas | **Sí** |
| Análisis estático de seguridad | CodeQL (`security-extended`) | Codificación / verificación | Inyecciones y otras vulnerabilidades en el código propio | **Sí** (HIGH/CRITICAL) |
| Calidad y seguridad del código | SonarQube Community (efímero) | Codificación / verificación | Bugs, code smells, hotspots; Quality Gate | **Sí** |
| Actualización de dependencias | Dependabot (maven, docker, actions, terraform) | Mantenimiento continuo | Dependencias con CVEs conocidos sin actualizar | Indirecto (sus PRs pasan los gates) |
| Tests | JUnit 5 + REST Assured | Construcción | Regresiones funcionales | Bloquea `build-scan` |
| Imagen endurecida | Dockerfile multi-stage, no root, sin apk | Construcción | Superficie de ataque y privilegios en el contenedor | |
| Escaneo de imagen | Trivy image | Empaquetado | CVEs en el SO base y en librerías dentro de la imagen | **Sí** (HIGH/CRITICAL) |
| Repositorio de artefactos | Nexus (proxy + hosted, efímero) | Publicación | Dependencias sin control; artefactos sin trazabilidad ni inmutabilidad | Bloquea `deploy-smoke` |
| Validación de IaC | `terraform fmt` + `validate` | Diseño / configuración | IaC inválida o inconsistente | Bloquea `deploy-smoke` |
| Escaneo de IaC | Trivy config (Terraform, k8s, Dockerfile) | Diseño / configuración | Malas configuraciones (IAM con `*`, contenedores privilegiados) | Bloquea `deploy-smoke` |
| Hardening en Kubernetes | `securityContext` + Pod Security `restricted` | Despliegue | Escalada de privilegios y abuso del contenedor | Rechazo del pod |
| Prueba de despliegue | kind + `rollout status` + `/health` | Despliegue / verificación | Imagen que no arranca con las restricciones de seguridad | |
| Mínimo privilegio en CI | `permissions: contents: read`, `persist-credentials: false` | Transversal | Abuso del token del pipeline | |
| Versiones fijadas | Digests y SHA | Transversal | Ataques a la cadena de suministro (tags reapuntados) | |
| Resumen consolidado | `scripts/report.py` | Transversal | Hallazgos que pasan desapercibidos | |

## Cómo ejecutarlo paso a paso

### 1. Ver el pipeline en verde (~10 min, la mayor parte esperando)

1. Haz fork de este repositorio (o usa el original). Debe ser **público**: CodeQL es gratis solo en repos públicos.
2. En el fork, cambia `PIPELINE_REPO` en `.github/workflows/secure-pipeline.yml` por `<tu-usuario>/platform-devsecops-demo`.
3. *Settings > Actions > General*: permitir actions. *Settings > Code security*: activar **Dependabot alerts** y **security updates**; comprobar que el **default setup de CodeQL** está desactivado.
4. Haz push a `main`.
5. En *Actions*, abre el run de `ci`: verás los 8 jobs y, abajo, el **resumen** con el estado de cada job, la tabla de hallazgos y el artefacto publicado en Nexus.

### 2. Ver los gates romperse (demo, < 10 min)

Requisitos: Bash (Linux, macOS, Git Bash o WSL) y `git`. Opcional: GitHub CLI (`gh`) para que el PR se abra solo.

```bash
bash docs/demo/01-secreto-falso.sh           # PR con una clave de AWS FALSA → falla "secrets"
bash docs/demo/02-dependencia-vulnerable.sh  # PR con log4j 2.14.1 (Log4Shell) → falla "build-scan"
bash docs/demo/99-limpieza.sh                # cierra PRs, borra ramas y verifica main
```

Guion completo, salidas esperadas y cómo reacciona cada control: [`docs/12-demo-paso-a-paso.md`](docs/12-demo-paso-a-paso.md).

### 3. Probar las piezas en local (opcional)

Solo hace falta Docker. Cada documento de `docs/` tiene una sección *Cómo probarlo*. Lo esencial:

```bash
./mvnw verify                                                   # tests (JDK 21)
docker build -t secure-api:ci .                                 # imagen
bash scripts/trivy.sh image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 secure-api:ci
bash scripts/trivy.sh config --severity HIGH,CRITICAL --exit-code 1 .
python3 -m unittest discover -s scripts -p "test_*.py"         # tests de report.py y sarif_gate.py
docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint:1.7.12  # sintaxis de los workflows
```

## Reutilizarlo en otro repositorio

```yaml
# .github/workflows/ci.yml de tu repositorio
on: { push: { branches: [main] }, pull_request: {} }
permissions: { contents: read, security-events: write }
jobs:
  ci:
    uses: miguelgrasso/platform-devsecops-demo/.github/workflows/secure-pipeline.yml@main
    with: { image-name: mi-api, java-version: "21" }
```

Requisitos del repositorio que lo usa (pom + `mvnw`, `Dockerfile`, `k8s/`...): [`docs/04-github-actions-reusable.md`](docs/04-github-actions-reusable.md#contrato-con-el-repositorio-consumidor).

## Estructura

```text
.
├── src/, pom.xml, mvnw          API Quarkus y tests
├── Dockerfile, .dockerignore    imagen endurecida
├── k8s/                         Namespace, Deployment, Service, Kustomization
├── terraform/                   ECR + rol IAM (OIDC), solo validado
├── scripts/                     nexus-setup, sonar-setup, sonar-quality-gate, smoke-test, trivy, report.py, sarif_gate.py
├── .github/workflows/           secure-pipeline.yml (reutilizable) y ci.yml (consumidor)
├── .github/dependabot.yml       actualizaciones semanales
├── .gitleaks.toml, .gitleaksignore   reglas y excepciones justificadas de Gitleaks
└── docs/                        documentación por tema y demo
```

## Documentación

Cada documento sigue la estructura *Qué es / Por qué está aquí / Cómo funciona / Cómo probarlo / Errores comunes*.

| # | Tema |
|---|---|
| [01](docs/01-arquitectura.md) | Arquitectura y controles por fase del SSDLC |
| [02](docs/02-api-quarkus.md) | API Quarkus |
| [03](docs/03-docker.md) | Docker: imagen endurecida |
| [04](docs/04-github-actions-reusable.md) | GitHub Actions: pipeline reutilizable |
| [05](docs/05-secretos-gitleaks-trufflehog.md) | Secretos: Gitleaks y TruffleHog |
| [06](docs/06-dependencias-dependabot.md) | Dependencias: Dependabot |
| [07](docs/07-sast-codeql-sonarqube.md) | SAST: CodeQL y SonarQube |
| [08](docs/08-nexus.md) | Nexus |
| [09](docs/09-trivy-imagenes-e-iac.md) | Trivy: imágenes e IaC |
| [10](docs/10-terraform-aws.md) | Terraform (AWS) sin apply |
| [11](docs/11-kubernetes-kind.md) | Kubernetes y kind |
| [12](docs/12-demo-paso-a-paso.md) | Demo paso a paso |
| [13](docs/13-glosario.md) | Glosario |
| [14](docs/14-comparativa-github-advanced-security.md) | Comparativa con GitHub Advanced Security |
| | [Decisiones de diseño](docs/decisiones.md) · [Preguntas frecuentes](docs/preguntas-frecuentes.md) |

Especificación original (requisitos, diseño y tareas): [`.kiro/specs/devsecops-reference/`](.kiro/specs/devsecops-reference/).

## Fuera de alcance

EKS, observabilidad, base de datos, frontend y despliegues reales en cloud.
