# Diseño: Repositorio de referencia DevSecOps (SSDLC)

> Cubre los requisitos de `requirements.md`. Las versiones concretas de imágenes y actions se fijan y verifican al implementar cada tarea (no se inventan aquí).

## 1. Estructura del repositorio

```
.
├── README.md
├── pom.xml, mvnw, .mvn/                  # API Quarkus (Maven Wrapper)
├── src/main/java/com/example/secureapi/  # HealthResource, ItemsResource
├── src/test/java/com/example/secureapi/  # tests JUnit 5 + REST Assured
├── Dockerfile                            # multi-stage, no root
├── .dockerignore
├── k8s/                                  # deployment.yaml, service.yaml
├── terraform/                            # main.tf, variables.tf, outputs.tf, versions.tf
├── scripts/
│   ├── nexus-setup.sh                    # configura Nexus por REST
│   ├── sonar-setup.sh                    # crea token y espera a Sonar
│   ├── smoke-test.sh                     # kubectl apply + rollout + curl
│   ├── report.py                         # consolida SARIF/JSON -> job summary
│   └── test_report.py                    # tests del script Python
├── .github/
│   ├── dependabot.yml
│   └── workflows/
│       ├── secure-pipeline.yml           # reusable (workflow_call)
│       └── ci.yml                        # consumidor (6 líneas)
└── docs/
    ├── 01-arquitectura.md ... 13-glosario.md
    ├── 14-comparativa-github-advanced-security.md
    ├── decisiones.md, preguntas-frecuentes.md
    └── demo/
        ├── 01-secreto-falso.sh
        ├── 02-dependencia-vulnerable.sh
        └── 99-limpieza.sh
```

Nombres de archivo en inglés o neutros; contenido y comentarios en español.

## 2. Flujo del pipeline

```mermaid
flowchart LR
  A[push / PR] --> T[test]
  A --> S[secrets<br/>GATE]
  A --> SA[sast<br/>GATE]
  A --> N[nexus]
  A --> IAC[iac-validate]
  T --> B[build-scan<br/>GATE]
  B --> D[deploy-smoke]
  S --> D
  SA --> D
  IAC --> D
  N --> D
  T --> R[report]
  S --> R
  SA --> R
  B --> R
  D --> R
```

Dependencias (`needs`):

| Job | needs | Notas |
|---|---|---|
| `test` | nada | Rápido, da feedback temprano. |
| `secrets` | nada | Corre en paralelo. Gate. |
| `sast` | nada | Paralelo; es el más lento (Sonar arranca 1 a 2 min). Gate. |
| `nexus` | nada | Paralelo, en su propio runner (no comparte RAM con Sonar). |
| `iac-validate` | nada | Paralelo. |
| `build-scan` | `test` | No tiene sentido construir si los tests fallan. Gate. |
| `deploy-smoke` | `secrets`, `sast`, `build-scan`, `iac-validate`, `nexus` | Un fallo en cualquiera lo omite. |
| `report` | todos, con `if: always()` | Resumen incluso con fallos. |

Tiempo objetivo: el camino crítico es `sast` (o `test` → `build-scan` → `deploy-smoke`). Estimado 6 a 9 min; **se mide en la primera ejecución real**.

## 3. Componentes

### 3.1 API Quarkus
- Extensiones: `quarkus-rest` (con Jackson para JSON). Sin base de datos.
- `GET /health` → `{"status":"UP"}` (endpoint propio; es lo que piden los requisitos, no `smallrye-health`, para no añadir dependencias).
- `GET /items` → lista fija de 3 items (`id`, `name`).
- Tests: `/health` 200 y `UP`; `/items` 200 con 3 elementos; `/items` con contenido de un campo concreto.
- Puerto 8080. Perfil de producción con `quarkus.http.host=0.0.0.0`.

### 3.2 Dockerfile
- Etapa 1 `build`: `maven:3-eclipse-temurin-21` (versión y digest fijados) compila con `mvn -B package -DskipTests` (los tests ya corrieron en `test`).
- Etapa 2 runtime: `eclipse-temurin:21-jre-alpine` (fijada por digest). Copia solo `target/quarkus-app/`.
- Usuario `app` con UID 10001, `USER 10001` numérico (necesario para que `runAsNonRoot` de k8s lo valide).
- `HEALTHCHECK` con `wget --spider` de BusyBox (ya incluido en Alpine, evita instalar `curl`). Se documenta como compromiso.
- `.dockerignore` para no copiar `.git`, `target`, `docs`.
- Riesgo conocido: CVEs HIGH en la imagen base pueden romper el gate sin cambios nuestros. Mitigación: `--ignore-unfixed` y Dependabot de docker para subir la base; se explica en `docs/09`.

### 3.3 Kubernetes
- `Deployment` (1 réplica, imagen `secure-api:ci` cargada en kind con `kind load docker-image`, `imagePullPolicy: IfNotPresent`).
- `securityContext` de pod: `runAsNonRoot`, `runAsUser: 10001`, `seccompProfile: RuntimeDefault`. De contenedor: `allowPrivilegeEscalation: false`, `readOnlyRootFilesystem: true`, `capabilities.drop: [ALL]`.
- `emptyDir` en `/tmp`. Requests 100m CPU / 128Mi; limits 500m / 256Mi (ajustables tras probar; JVM 21 en contenedor respeta el límite).
- Probes liveness y readiness en `/health`.
- `Service` ClusterIP en puerto 80 → 8080. El smoke test usa `kubectl port-forward` y `curl`, sin Ingress.

### 3.4 Terraform
- `versions.tf` (terraform y provider aws con versión acotada), `main.tf`, `variables.tf`, `outputs.tf`.
- `aws_ecr_repository`: `image_tag_mutability = "IMMUTABLE"`, `scan_on_push = true`, cifrado KMS por defecto de AWS (`AES256`).
- `aws_iam_role` para el pipeline con **trust policy OIDC de GitHub** restringida al repo y rama (`token.actions.githubusercontent.com`, condición `sub`) y una política con solo `ecr:GetAuthorizationToken` (necesita `Resource: "*"`, por diseño de AWS) y acciones de push limitadas al ARN del ECR.
- El provider se configura sin credenciales; `terraform init -backend=false` y `validate` no contactan a AWS. Variables con defaults para que `validate` funcione.
- Trivy config puede marcar hallazgos (p. ej. falta de KMS CMK en ECR). Se resuelven o se silencian con `.trivyignore` justificado (ejemplo vivo para la FAQ).

### 3.5 Workflow reusable (`secure-pipeline.yml`)
- `on.workflow_call.inputs`: `image-name` (string, requerido), `java-version` (string, default `"21"`).
- `permissions: contents: read` a nivel de workflow; cada job amplía solo lo necesario.
- Permisos extra: `sast` → `security-events: write`; `build-scan` → `security-events: write` (subir SARIF de Trivy; opcional); `report` → `actions: read` si descarga artifacts del mismo run (no hace falta, `download-artifact` usa el run actual).
- **Limitación importante:** un workflow llamado no puede tener más permisos que el que lo llama. Por eso `ci.yml` declara `permissions` con `security-events: write`. Se documenta (error común).
- Concurrency en el consumidor no es necesaria; se omite para respetar las 6 líneas.

Detalle por job:

| Job | Implementación |
|---|---|
| `test` | `actions/checkout`, `actions/setup-java` (Temurin, caché Maven), `./mvnw -B verify`. |
| `secrets` | `checkout` con `fetch-depth: 0`. Gitleaks (binario oficial o `gitleaks/gitleaks-action`; se decide en la tarea según licencia: la action exige licencia para organizaciones, para cuenta personal es gratis). TruffleHog con `trufflesecurity/trufflehog` action, `extra_args: --only-verified`. Config `.gitleaks.toml` solo con allowlist justificada. |
| `sast` | `services: sonarqube` (imagen `sonarqube:<LTS>-community` fijada) con `SONAR_ES_BOOTSTRAP_CHECKS_DISABLE=true` (evita tocar `vm.max_map_count` porque los service containers arrancan antes de los steps). Pasos: CodeQL `init` (java-kotlin, `build-mode: none` o manual con mvnw) → `analyze` (SARIF a `results/`) → `scripts/sonar-setup.sh` (espera `status=UP`, cambia pass de admin, genera token) → `./mvnw sonar:sonar` → consulta `api/qualitygates/project_status` y **falla** si no es `OK`. Sube SARIF de CodeQL como artifact y a Code Scanning (repo público). |
| `nexus` | `docker run` de `sonatype/nexus3:<versión>` (no service container, para controlar volumen y contraseña inicial). `scripts/nexus-setup.sh`: espera `/service/rest/v1/status`, lee o fija contraseña admin, la cambia por una aleatoria con `::add-mask::`, crea `maven-hosted` (releases y snapshots), `maven-central-proxy` y grupo `maven-public`. Genera `settings.xml` con mirror al grupo y credenciales por variable. `./mvnw -s settings.xml deploy` con `distributionManagement` apuntando al hosted vía propiedad. Paso final: `GET /service/rest/v1/search?repository=maven-releases` y falla si el artefacto no aparece. |
| `build-scan` | `docker build -t <image-name>:ci`. Trivy 1: `format: json`, `exit-code: 0` (para el reporte). Trivy 2: `format: sarif`, igual. Trivy 3: `severity: HIGH,CRITICAL`, `ignore-unfixed: true`, `exit-code: 1` (el gate). Sube artifacts. Guarda la imagen con `docker save` como artifact para `deploy-smoke` (misma imagen que se escaneó). |
| `iac-validate` | `hashicorp/setup-terraform`; `terraform fmt -check -recursive`, `init -backend=false`, `validate`; Trivy `config` sobre `terraform/` y `k8s/`, `severity: HIGH,CRITICAL`, `exit-code: 1`. |
| `deploy-smoke` | Descarga la imagen, `helm/kind-action` (nodo fijado), `kind load image-archive`, `scripts/smoke-test.sh`: `kubectl apply -f k8s/`, `rollout status --timeout=120s`, `port-forward` y `curl -f /health`. En fallo imprime `kubectl describe` y logs. |
| `report` | `if: always()`; descarga artifacts; `python3 scripts/report.py` escribe la tabla en `$GITHUB_STEP_SUMMARY`. |

### 3.6 Script `report.py`
- Entrada: directorio de artifacts. Descubre `*.sarif` y `trivy-*.json`.
- Salida Markdown: tabla `Herramienta | CRITICAL | HIGH | MEDIUM | LOW | Total`, y estado de cada job si se pasa por argumento.
- SARIF: cuenta `runs[].results[]` por `level` (`error`→HIGH, `warning`→MEDIUM, `note`→LOW) o por `properties.security-severity` si existe.
- Trivy JSON: cuenta `Results[].Vulnerabilities[].Severity` y `Misconfigurations[]`.
- Biblioteca estándar solamente; tolera archivos faltantes; tests con `unittest` y fixtures mínimas.

### 3.7 Consumidor `ci.yml` (6 líneas de YAML efectivas, sin contar comentarios)
```yaml
on: [push, pull_request]
permissions: { contents: read, security-events: write }
jobs:
  ci:
    uses: ./.github/workflows/secure-pipeline.yml
    with: { image-name: secure-api, java-version: "21" }
```
Para otros equipos se documenta la variante `uses: <org>/<repo>/.github/workflows/secure-pipeline.yml@v1`.

### 3.8 Dependabot
Cuatro bloques `package-ecosystem` (`maven` en `/`, `docker` en `/`, `github-actions` en `/`, `terraform` en `/terraform`), `schedule.interval: weekly`, `open-pull-requests-limit` acotado y agrupación de actualizaciones menores.

### 3.9 Demo
- `01-secreto-falso.sh`: crea rama `demo/secreto-falso`, añade `demo-secrets.env` con un valor claramente falso en formato reconocible (p. ej. clave con prefijo `AKIA` y sufijo `EXAMPLE`, la clave de ejemplo de la documentación de AWS), commit, `git push`, abre PR con `gh` si existe o imprime el enlace.
- `02-dependencia-vulnerable.sh`: rama `demo/dependencia-vulnerable`, añade al `pom.xml` `log4j-core` 2.14.1 (CVE-2021-44228, CRITICAL). **Se verifica con Trivy local antes de documentar.** Resultado esperado: `build-scan` rojo, `deploy-smoke` omitido; Dependabot propone la actualización cuando analiza el repo (semanal, o manual desde la pestaña Insights → Dependency graph → Dependabot); SonarQube no la detecta (Community no hace SCA) y se explica por qué.
- `99-limpieza.sh`: con confirmación, borra ramas locales y remotas `demo/*`, cierra PRs si hay `gh`, y verifica que `main` no contiene el secreto ni la dependencia.
- Todos con `set -euo pipefail`, comprobación de que se parte de `main` limpio y mensajes en español.

## 4. Verificación de recursos del runner (diseño)
- Repo público: 4 vCPU, 16 GB. Sonar (~3 GB) y Nexus (~3 GB) van en **jobs distintos**, sin coexistir.
- Se limita el heap de Nexus con `INSTALL4J_ADD_VM_PARAMS=-Xms512m -Xmx1g -XX:MaxDirectMemorySize=1g` y el de Sonar con `SONAR_WEB_JAVAOPTS`, `SONAR_CE_JAVAOPTS`, `SONAR_SEARCH_JAVAOPTS` para dejar margen incluso en un runner de 7 GB.
- El primer run real registra memoria con `free -m` al final de cada job y se anota en `docs/decisiones.md`.
- Alternativa si algo no cabe: input opcional `enable-sonar` (default `true`).

## 5. Comparativa con GitHub Advanced Security (`docs/14`)
Contenido planeado:

| Capacidad | Este repo (público, gratis) | Con GHAS (repo privado) |
|---|---|---|
| SAST | CodeQL (gratis por ser público) + SonarQube Community | Code scanning con CodeQL, integrado en PRs y en la pestaña Security |
| Secretos | Gitleaks + TruffleHog en CI (detectan **después** del push) | Secret scanning con **push protection** (bloquea **antes** del push), patrones de socios y validez |
| Dependencias | Dependabot alerts y PRs (gratis) + Trivy en imagen | Dependabot igual; añade **dependency review** que bloquea PRs con dependencias vulnerables |
| Vista central | Resumen del job y artifacts | Security overview, campañas, métricas por organización |
| Costo | 0 en repo público | Licencia por committer activo (consultar precio vigente en la documentación de GitHub; ha cambiado a licencias separadas de Secret Protection y Code Security) |
| Qué haría diferente el pipeline | n/a | Quitar Gitleaks si se confía en push protection; sustituir el resumen por Security overview; activar dependency review en PRs |

Se incluirá también "qué ganamos y qué perdemos" y una advertencia de que **precios y planes se verifican en la fuente oficial** antes de decidir.

## 6. Decisiones principales (se desarrollan en `docs/decisiones.md`)

| Decisión | Alternativa descartada | Razón |
|---|---|---|
| Nexus efímero por job | Nexus permanente | Cero costo y cero mantenimiento; demo reproducible. Contra: el artefacto se pierde al terminar el job. |
| Terraform sin apply | Plan contra AWS | Sin credenciales ni cuenta cloud; el riesgo cae en validar y escanear. |
| Sonar y Nexus en jobs separados | Un solo job | RAM del runner y fallos aislados. |
| Gitleaks bloquea, TruffleHog complementa | Solo TruffleHog | `--only-verified` no marca secretos falsos. |
| Trivy sobre la imagen para dependencias | Solo escaneo del `pom.xml` | Lo que se despliega es la imagen. |
| Maven Wrapper | Instalar Maven | Reproducible en cualquier máquina y en CI. |
| `iac-validate` bloquea el despliegue | Informativo | Una configuración insegura no debe desplegarse. |
| Actions por tag mayor + Dependabot | SHA para todas | Legibilidad en una plantilla didáctica; Dependabot mantiene al día. Se pinea por SHA las de terceros menos conocidas. |

## 7. Estrategia de pruebas

| Qué | Cómo, en local | Cómo, en CI |
|---|---|---|
| API | `./mvnw verify` (con JDK 21 vía Docker si hace falta) | job `test` |
| Dockerfile | `docker build` y `docker run`, `docker inspect` | `build-scan` |
| Trivy | `docker run aquasec/trivy` sobre imagen y carpetas | `build-scan`, `iac-validate` |
| Terraform | `docker run hashicorp/terraform` fmt y validate | `iac-validate` |
| Workflows | `actionlint` por Docker | ejecución real tras push |
| `report.py` | `python -m unittest` | job `report` y job `test` |
| Scripts Bash | `shellcheck` por Docker y ejecución | jobs `nexus`, `deploy-smoke` |
| Pipeline extremo a extremo | no posible en local | push a GitHub (lo hace el usuario) |

## 8. Riesgos de diseño

| Riesgo | Mitigación |
|---|---|
| Nexus 3 Community Edition reciente impone EULA y límites de uso | Fijar versión y revisar al implementar; si exige aceptación, el script la acepta y se documenta; alternativa: versión OSS anterior. |
| Gitleaks-action pide licencia en organizaciones | Usar el binario oficial por línea de comandos si hace falta; la cuenta es personal. |
| Falsos positivos o CVEs nuevos en la imagen base rompen `main` | `ignore-unfixed`, `.trivyignore` con justificación y fecha, Dependabot de docker. |
| CodeQL con `build-mode: none` para Java | Disponible para Java; se valida en la primera ejecución. |
| No puedo ejecutar GitHub Actions desde aquí | La verificación final requiere que hagas `git push`; yo valido todo lo posible en local y corrijo con los logs que me pases. |

---

## 9. Ampliación: plataforma agéntica

### 9.1 Componentes nuevos

```
platform/
├── agent-policy.json            # política como código (capacidades y modos)
├── schemas/platform-summary.schema.json
├── mcp/server.py                # servidor MCP de solo lectura (stdio)
├── mcp/mcp.example.json         # registro de ejemplo para Kiro u otro cliente
└── evals/                       # golden tasks y runner
scripts/
├── findings.py                  # normaliza SARIF/Trivy/Sonar/k8s a una lista común
├── report.py                    # + salida --json
└── agent/
    ├── policy.py                # evaluador de política
    ├── knowledge.py             # base de conocimiento de remediación (reglas)
    ├── triage.py                # agente de triaje (seguridad + Kubernetes)
    ├── llm.py                   # cliente opcional compatible con OpenAI
    └── github_comment.py        # crea o actualiza un único comentario en el PR
catalog-info.yaml                # entidad Backstage
.github/workflows/
├── dependabot-automerge.yml     # agente de dependencias (modo act)
└── platform-selftest.yml        # tests, lint y evals de la propia plataforma
.kiro/hooks/                     # agente en el IDE
```

### 9.2 Flujo del agente de triaje

```mermaid
flowchart LR
  gates[jobs del pipeline] -->|reports-* artifacts| triage
  triage[agent-triage] --> pol{policy.py<br/>capacidad permitida?}
  pol -->|no| skip[resumen: denegado + motivo]
  pol -->|sí| rules[knowledge.py<br/>reglas deterministas]
  rules --> llm{¿secreto AI_API_KEY?}
  llm -->|no| out[recomendación]
  llm -->|sí| enrich[llm.py: solo campos estructurados] --> out
  out --> comment[comentario único en el PR]
  out --> audit[agent-audit.json]
```

- Condición del job: `always()`, evento `pull_request`, PR del mismo repo (no forks) y algún job en `failure`.
- Permisos: `contents: read`, `pull-requests: write`. Sin `security-events`, sin escritura de código.
- Secretos opcionales del reusable: `AI_API_KEY`; variables `AI_BASE_URL` y `AI_MODEL`. Sin ellos, motor `rules`. El consumidor de 6 líneas no pasa secretos; quien quiera el modelo añade `secrets: inherit` (7.ª línea, documentada).

### 9.3 Agente de dependencias (nivel 3)

`dependabot-automerge.yml` en `pull_request` de `dependabot[bot]`: `dependabot/fetch-metadata` (fijado por SHA) → `policy.py` evalúa `automerge-dependencies` con ecosistema y tipo de actualización → si se permite, `gh pr merge --auto --squash`. El merge efectivo solo ocurre cuando GitHub ve pasar los checks requeridos (ruleset de la rama `main`, configuración que hace el usuario). Si *auto-merge* no está habilitado en el repo, avisa y no falla.

### 9.4 MCP

JSON-RPC 2.0 por stdio, métodos `initialize`, `tools/list`, `tools/call` y `ping`. Herramientas de solo lectura; `estado_pipeline` usa la API pública de GitHub (token opcional `GITHUB_TOKEN` de solo lectura). Rutas relativas al propio archivo del servidor. El registro en Kiro va en `.kiro/settings/mcp.json`, local y fuera de git, con ruta absoluta, porque la documentación de Kiro no garantiza la resolución de rutas relativas.

### 9.5 Evals

`platform/evals/tasks/*.json`: entrada (carpeta de fixtures o contexto de política), agente o capacidad, y expectativas (`must_contain`, `must_not_contain`, `decision`). `run_evals.py` imprime la tasa de acierto, escribe el resumen y sale con 1 si no es 100 %.
