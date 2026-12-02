# 13. Glosario

## Qué es

La lista de términos técnicos que aparecen en el repositorio, cada uno con una definición breve y el lugar donde se usa.

## Por qué está aquí

DevSecOps mezcla vocabulario de desarrollo, operaciones y seguridad, y muchas siglas se parecen (SAST, SCA, SARIF, SBOM). Este documento permite leer el resto de `docs/` sin conocimientos previos: cuando un término no esté claro, búscalo aquí.

## Cómo funciona

Términos en orden alfabético. Entre paréntesis, el archivo donde aparecen o se explican en detalle.

| Término | Definición |
|---|---|
| **Artifact (GitHub Actions)** | Archivo que un job guarda para que otro job o una persona lo descargue: reportes SARIF/JSON, la imagen exportada. Caduca (aquí, 1 a 7 días). (`secure-pipeline.yml`) |
| **Artefacto (Maven)** | El binario que produce un proyecto, identificado por `groupId:artifactId:version` (aquí `com.example:secure-api:1.0.0-SNAPSHOT`). (`08-nexus.md`) |
| **BOM** (*Bill of Materials*) | En Maven, un pom que fija las versiones de un conjunto de dependencias. El BOM de Quarkus evita mezclar versiones incompatibles. (`pom.xml`) |
| **Capabilities (Linux)** | Privilegios del kernel divididos en piezas (abrir sockets crudos, cambiar dueños de archivos...). `drop: [ALL]` los quita todos. (`k8s/deployment.yaml`) |
| **CI/CD** | Integración continua / entrega continua: cada cambio se compila, prueba y (si procede) despliega automáticamente. |
| **CVE** | *Common Vulnerabilities and Exposures*: identificador público de una vulnerabilidad conocida (p. ej. `CVE-2021-44228`, Log4Shell). |
| **CVSS** | Puntuación de 0 a 10 de la gravedad de una vulnerabilidad. 9,0+ CRITICAL; 7,0-8,9 HIGH; 4,0-6,9 MEDIUM; menos, LOW. (`report.py`) |
| **Digest** | Hash `sha256:` que identifica una imagen de contenedor de forma inmutable. Un tag puede cambiar; un digest no. (`Dockerfile`, workflow) |
| **Distroless** | Imagen base sin shell ni gestor de paquetes, solo el runtime. Alternativa más estricta a Alpine. (`decisiones.md`) |
| **Efímero** | Que existe solo durante un job y desaparece después (Nexus, SonarQube y kind en este pipeline). |
| **Falso positivo** | Hallazgo que una herramienta marca como problema pero no lo es. Se silencia con una excepción **justificada**. (`preguntas-frecuentes.md`) |
| **Gate** | Control que **detiene** el pipeline si no se cumple un criterio. Aquí: `secrets`, `sast` y `build-scan`. Se implementa con `needs:`. |
| **GHAS** | GitHub Advanced Security, funciones de seguridad de pago de GitHub. (`14-comparativa-github-advanced-security.md`) |
| **Hosted repository** | Repositorio de Nexus donde se publican artefactos propios (`ci-releases`, `ci-snapshots`). |
| **Group repository** | Repositorio virtual de Nexus que agrupa otros bajo una sola URL (`ci-group`). |
| **IaC** | *Infrastructure as Code*: infraestructura descrita en archivos versionados (Terraform, manifiestos de Kubernetes). |
| **Job summary** | Página de resumen de un run de GitHub Actions; se escribe en `$GITHUB_STEP_SUMMARY`. (`report.py`) |
| **kind** | *Kubernetes in Docker*: clúster Kubernetes cuyos nodos son contenedores. (`11-kubernetes-kind.md`) |
| **Kustomize** | Herramienta integrada en `kubectl` (`apply -k`) para componer manifiestos. (`k8s/kustomization.yaml`) |
| **Mínimo privilegio** | Dar a cada identidad (job, rol IAM, contenedor) solo los permisos imprescindibles. |
| **Mirror (Maven)** | Repositorio que sustituye a otro. `mirrorOf *` hace que todas las descargas pasen por Nexus. |
| **Multi-stage build** | Dockerfile con varias etapas `FROM`; solo la última forma la imagen final. (`03-docker.md`) |
| **OIDC** | *OpenID Connect*. Aquí: GitHub Actions obtiene credenciales temporales de AWS sin claves guardadas. (`terraform/main.tf`) |
| **Pod Security Admission** | Control de Kubernetes que rechaza pods que no cumplen un perfil (`restricted`). (`k8s/namespace.yaml`) |
| **Proxy repository** | Repositorio de Nexus que descarga de uno remoto (Maven Central) y guarda una copia. (`maven-central-proxy`) |
| **Push protection** | Función de GitHub que rechaza un `git push` que contiene un secreto reconocido. |
| **Quality Gate** | Conjunto de condiciones de SonarQube (cobertura, bugs, vulnerabilidades en código nuevo) que deciden si el análisis aprueba. |
| **Reusable workflow** | Workflow de GitHub Actions con `on: workflow_call` que otros workflows invocan con `uses:`. (`04-github-actions-reusable.md`) |
| **Runner** | Máquina que ejecuta un job. `ubuntu-latest` en repo público: 4 vCPU, 16 GB RAM. |
| **SARIF** | *Static Analysis Results Interchange Format*: JSON estándar para resultados de análisis. Lo producen CodeQL, Gitleaks y Trivy, y lo lee GitHub Code Scanning. |
| **SAST** | *Static Application Security Testing*: análisis del código fuente sin ejecutarlo. (CodeQL, SonarQube) |
| **SBOM** | *Software Bill of Materials*: inventario de todos los componentes de un software y sus versiones. Trivy puede generarlo (`trivy image --format cyclonedx`). Permite responder "¿usamos log4j 2.14?" en segundos. |
| **SCA** | *Software Composition Analysis*: análisis de vulnerabilidades en las dependencias. (Trivy, Dependabot) |
| **Seccomp** | Filtro del kernel que limita las llamadas al sistema que un proceso puede hacer. `RuntimeDefault` usa el perfil por defecto del runtime. |
| **Secret scanning** | Detección de credenciales en el código. Aquí con Gitleaks y TruffleHog. |
| **Service container** | Contenedor que GitHub Actions arranca junto a un job (aquí SonarQube). |
| **Shift left** | Mover los controles de seguridad hacia el inicio del ciclo (PR, commit) en lugar del final (producción). |
| **Smoke test** | Prueba mínima tras desplegar: ¿arranca y responde? (`scripts/smoke-test.sh`) |
| **SNAPSHOT** | Versión Maven en desarrollo (`1.0.0-SNAPSHOT`); se puede sobrescribir. Una *release* (`1.0.0`) no. |
| **SSDLC** | *Secure Software Development Life Cycle*: ciclo de desarrollo con controles de seguridad en cada fase (diseño, codificación, construcción, pruebas, despliegue, operación). |
| **Supply chain (cadena de suministro)** | Todo lo que participa en producir el software: dependencias, imágenes base, actions, herramientas. Un ataque a cualquier eslabón afecta al resultado. |
| **Token (GITHUB_TOKEN)** | Credencial temporal que GitHub da a cada job; sus permisos se limitan con `permissions:`. |
| **Verificado (TruffleHog)** | Secreto que TruffleHog probó contra el servicio real y funciona. |

## Cómo probarlo

- Busca un término en el repositorio para verlo en contexto, por ejemplo `git grep -n "seccompProfile"` o `git grep -n "SARIF"`.
- Comprueba que entiendes los cinco términos clave explicando con tus palabras qué hace cada uno en el pipeline: **gate**, **SAST**, **SCA**, **SARIF** y **digest**. Si dudas en alguno, vuelve a su documento de referencia.

## Errores comunes

| Confusión | Aclaración |
|---|---|
| SAST y SCA son lo mismo | SAST analiza **el código propio** (CodeQL, SonarQube). SCA analiza **las dependencias** (Trivy, Dependabot). Por eso SonarQube no detecta la dependencia vulnerable de la demo. |
| SARIF y SBOM son lo mismo | SARIF es un formato de **resultados** de análisis. SBOM es un **inventario** de componentes. |
| Tag y digest son equivalentes | El tag (`21-jre-alpine`) puede apuntar mañana a otra imagen. El digest (`sha256:...`) es inmutable. |
| Todo job que falla es un gate | Un gate es un control con criterio de bloqueo explícito del que depende el despliegue (`needs:`). `report` puede mostrar hallazgos sin bloquear nada. |
| "Verificado" significa "revisado por una persona" | En TruffleHog significa que la credencial se probó contra el servicio real y **funciona**. |
| Snapshot y release se publican igual | Una `-SNAPSHOT` se puede sobrescribir; una release (`ALLOW_ONCE` en Nexus) no. |
