# Requisitos: Repositorio de referencia DevSecOps (SSDLC)

> Estado: **BORRADOR, pendiente de aprobación.** No se implementa nada hasta aprobar este documento, luego `design.md` y luego `tasks.md`.

## 1. Propósito

Un repositorio de referencia que muestre cómo automatizar controles de seguridad en CI a lo largo del SSDLC, y que otros equipos puedan reutilizar como plantilla llamando a un workflow reusable. Debe poder ejecutarse y demostrarse en 5 a 10 minutos, sin costo de cloud.

Flujo objetivo: API Quarkus → contenedor → Git y CI con gates → artefactos en Nexus → Kubernetes (kind en CI) → plantilla reutilizable.

## 2. Alcance

**Dentro:** API Quarkus, Dockerfile, manifiestos k8s, módulo Terraform (sin apply), workflow reusable, workflow consumidor, Dependabot, escenarios de demo, documentación en español.

**Fuera:** EKS, observabilidad, base de datos, frontend, despliegues reales en cloud.

## 3. Requisitos funcionales

Cada requisito tiene un ID para trazarlo en `tasks.md`. Formato: "El sistema DEBE ...", con criterio de aceptación verificable.

### RF-01 API Quarkus
- Java 21, Quarkus, Maven.
- `GET /health` responde 200 con un JSON de estado.
- `GET /items` responde 200 con una lista fija de items (sin base de datos).
- 2 o 3 tests con JUnit 5 y REST Assured. `mvn verify` pasa.
- *Aceptación:* `mvn verify` en verde; `curl /health` y `curl /items` responden lo esperado.

### RF-02 Dockerfile endurecido
- Multi-stage (build y runtime separados), imagen base slim con versión fijada (idealmente por digest).
- `USER` no root con UID numérico, sin herramientas innecesarias (sin compiladores, sin shell de depuración extra), `HEALTHCHECK`.
- *Aceptación:* la imagen construye, corre como no root, y `docker inspect` muestra el healthcheck.

### RF-03 Manifiestos Kubernetes (`k8s/`)
- `Deployment` y `Service`.
- `securityContext`: `runAsNonRoot: true`, `readOnlyRootFilesystem: true`, `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `seccompProfile: RuntimeDefault`.
- `requests` y `limits` de CPU y memoria; probes de liveness y readiness sobre `/health`.
- Volumen `emptyDir` para `/tmp`, necesario por el filesystem de solo lectura.
- *Aceptación:* `kubectl apply` funciona en kind y `rollout status` termina bien; Trivy config no reporta HIGH/CRITICAL.

### RF-04 Terraform (`terraform/`)
- Módulo mínimo de AWS: repositorio ECR y rol IAM de mínimo privilegio para el pipeline (solo push a ese ECR).
- En CI solo `terraform fmt -check`, `terraform validate` (con `init -backend=false`) y `trivy config`.
- Sin credenciales, sin backend remoto, sin `apply`, sin `plan` contra AWS.
- *Aceptación:* los tres chequeos pasan sin ninguna credencial AWS configurada.

### RF-05 Workflow reusable `.github/workflows/secure-pipeline.yml`
- Trigger `workflow_call` con inputs `image-name` y `java-version`.
- Jobs:

| Job | Contenido | Es gate |
|---|---|---|
| `test` | `mvn verify` | no |
| `secrets` | Gitleaks y TruffleHog (`--only-verified`) | **sí** |
| `sast` | CodeQL (`java-kotlin`) y SonarQube Community en service container | **sí** |
| `nexus` | Nexus efímero, repo Maven configurado con script Bash, dependencias resueltas vía proxy, `mvn deploy` | no |
| `build-scan` | `docker build` y Trivy sobre la imagen; HIGH y CRITICAL rompen | **sí** |
| `iac-validate` | `terraform fmt`, `validate`, `trivy config` sobre `terraform/` y `k8s/` | no (ver nota) |
| `deploy-smoke` | kind, `kubectl apply`, `rollout status`, `curl /health` | no |
| `report` | Script Python que consolida SARIF y JSON de Trivy en una tabla en el job summary | no |

- `deploy-smoke` depende (`needs`) de `secrets`, `sast` y `build-scan`. Si cualquiera falla, no corre.
- `report` corre siempre (`if: always()`) para que haya resumen también cuando algo falla.
- *Nota:* `iac-validate` no está en la lista de gates del enunciado, pero un fallo ahí también debe bloquear `deploy-smoke`. **Decisión propuesta:** incluirlo en los `needs` de `deploy-smoke`, sin llamarlo "gate" formal en la tabla del README. Ver pregunta P-3.

### RF-06 Dependabot
- `.github/dependabot.yml`, frecuencia **semanal**, ecosistemas: `maven`, `docker`, `github-actions`, `terraform`.

### RF-07 Workflow consumidor `ci.yml`
- Invoca el reusable con **no más de 6 líneas de YAML** efectivas.
- *Aceptación:* un solo `uses:` con los inputs ejecuta todos los controles.

### RF-08 Escenarios de demo (`docs/demo/`, scripts Bash)
- **a. Secreto falso:** script que crea una rama con un secreto de formato de ejemplo (claramente falso) y abre un PR; el job `secrets` debe fallar.
- **b. Dependencia vulnerable:** script que cambia el `pom.xml` a una dependencia con CVE CRITICAL conocido; se documenta cómo reaccionan Dependabot, Trivy y SonarQube, y qué gate se rompe.
- **c. Limpieza:** script que revierte ambos escenarios (borra ramas, cierra PRs, restaura `pom.xml`).
- Los scripts son idempotentes, piden confirmación antes de acciones destructivas y no tocan `main`.

### RF-09 Nexus efímero
- Contenedor de Nexus Repository dentro del job, con script Bash que (1) espera a que esté listo, (2) cambia la contraseña inicial de admin, (3) crea repo Maven `hosted` (releases/snapshots) y repo `proxy` a Maven Central, y un grupo que los une.
- Maven usa el grupo como mirror (`settings.xml` generado) y publica con `mvn deploy` al hosted.
- *Aceptación:* al final del job, un listado de componentes por API de Nexus muestra el artefacto publicado.

### RF-10 Procesamiento de reportes (Python)
- Script que lee archivos SARIF (CodeQL, Trivy) y JSON de Trivy y escribe una tabla Markdown (herramienta, severidad, conteo) en `$GITHUB_STEP_SUMMARY`.
- Solo biblioteca estándar de Python; con tests simples.
- Debe tolerar archivos ausentes o vacíos sin romperse.

## 4. Requisitos de documentación (principal)

- **RD-01 `README.md`:** qué es, diagrama Mermaid del flujo, tabla "control → herramienta → fase SSDLC → riesgo que mitiga", ejecución paso a paso.
- **RD-02 `docs/01` a `docs/13`:** un archivo por tema (nombres exactos del enunciado). Cada uno, excepto el glosario, con la estructura: *Qué es / Por qué está aquí / Cómo funciona / Cómo probarlo / Errores comunes*. El glosario (`13`) cubre SSDLC, SAST, SARIF, gate, SBOM, proxy repo, entre otros.
- **RD-03 Comentarios en español** en cada workflow, Dockerfile, manifiesto y script, explicando cada bloque y **por qué**, no solo qué.
- **RD-04 `docs/decisiones.md`:** decisiones con alternativas descartadas (Nexus efímero vs permanente, Terraform sin apply, etc.).
- **RD-05 `docs/preguntas-frecuentes.md`:** agregar un control nuevo, silenciar un falso positivo con justificación, qué hacer si se expone un secreto real (revocar, rotar, limpiar historial).
- **RD-06 `docs/14-comparativa-github-advanced-security.md`:** comparativa entre lo que hace este repo (CodeQL gratuito por ser público, SonarQube Community, Gitleaks, TruffleHog, Dependabot, Trivy) y lo que ofrecería GitHub Advanced Security (code scanning, secret scanning con push protection, dependency review, security overview). Incluye tabla de capacidades, qué cambiaría en el pipeline si el repo fuera privado con GHAS, y qué se pierde o gana en cada caso. Mismo formato de cinco secciones.
- La documentación de cada pieza va en el **mismo commit** que la pieza.

## 5. Requisitos no funcionales y restricciones

| ID | Requisito |
|---|---|
| RNF-01 | Todo corre en GitHub Actions gratuito; sin cuentas cloud ni `apply`. |
| RNF-02 | Ningún secreto real. Los secretos de prueba son claramente falsos y solo existen en ramas de demo, nunca en `main`. |
| RNF-03 | Actions pineadas por tag mayor o SHA; imágenes base y de servicios (Nexus, SonarQube, kind node) con versión fija. |
| RNF-04 | `permissions: contents: read` por defecto; cada job amplía solo lo que necesita (por ejemplo `security-events: write` para CodeQL). |
| RNF-05 | Código y comentarios en español; nombres de archivo en inglés. |
| RNF-06 | YAML en todos los workflows y manifiestos. |
| RNF-07 | Demostrable en 5 a 10 minutos (ver sección 6). |
| RNF-08 | Fuera de alcance respetado (sin EKS, observabilidad, BD, frontend). |

## 6. Verificación de recursos del runner (restricción explícita)

Runners gratuitos de GitHub (`ubuntu-latest`):

| Tipo de repo | CPU | RAM | Disco |
|---|---|---|---|
| Público | 4 vCPU | 16 GB | 14 GB SSD |
| Privado | 2 vCPU | 7 GB | 14 GB SSD |

Consumo estimado, **a validar con una ejecución real** (no es un dato medido):

| Servicio | RAM aproximada | Notas |
|---|---|---|
| SonarQube Community | 2 a 3 GB (JVM de ES, web y CE) | Necesita `vm.max_map_count=262144` en el host del runner (`sudo sysctl`). Arranque de 1 a 2 min. |
| Nexus Repository | 2 a 3 GB (heap por defecto 2703 MB) | Arranque de 1 a 3 min. Se puede acotar con `INSTALL4J_ADD_VM_PARAMS`. |

Conclusiones:
- En **repo público (16 GB)** caben incluso a la vez, pero el diseño los ejecuta **en jobs separados**, así que nunca coinciden en la misma máquina.
- En **repo privado (7 GB)** cada uno cabe por separado, pero no juntos. Por eso `nexus` y `sast` son jobs distintos y no comparten runner.
- Tiempo: el arranque de ambos es el cuello de botella para los 5 a 10 minutos. Los jobs corren en paralelo para que el tiempo total sea el del job más lento.
- **Alternativa documentada si no cupieran:** Sonar con límites de heap reducidos, o desactivar SonarQube con un input opcional (`enable-sonar`) manteniendo CodeQL como SAST. Se documenta en `docs/decisiones.md`.

## 7. Criterios de aceptación globales

| ID | Criterio | Cómo se verifica |
|---|---|---|
| CA-01 | El pipeline pasa en verde en `main`. | Ejecución de Actions en `main`. |
| CA-02 | Un PR con el secreto falso falla en `secrets`. | Escenario 8a; job `secrets` rojo, `deploy-smoke` omitido. |
| CA-03 | Una dependencia con CVE CRITICAL conocido rompe el gate correspondiente, y está documentado cómo provocarlo. | Escenario 8b; falla `build-scan` (Trivy sobre imagen). |
| CA-04 | El artefacto queda publicado en Nexus dentro del job. | Paso final del job `nexus` lista el componente por API. |
| CA-05 | El consumidor ejecuta todos los controles solo con el `uses:`. | `ci.yml` de máximo 6 líneas ejecuta los 8 jobs. |
| CA-06 | Una persona nueva entiende el flujo leyendo solo README y `docs/`, y reproduce el demo en menos de 10 minutos. | Revisión de lectura y cronometraje del demo. |

## 8. Supuestos y riesgos

- **S-1:** El repo se publicará en GitHub; **recomendado público** para tener 4 vCPU y 16 GB y para que CodeQL sea gratuito. En repos privados CodeQL requiere GitHub Advanced Security (de pago).
- **S-2:** TruffleHog `--only-verified` solo marca secretos que logra validar contra el servicio real. Un secreto falso **no será verificado** y TruffleHog no fallará. Por eso **Gitleaks es quien bloquea el escenario 8a**, y TruffleHog queda como control complementario. Se documenta explícitamente. (Ver P-2.)
- **S-3:** Dependabot solo abre PRs en el repo en GitHub; no se puede "provocar" localmente. El escenario 8b documenta qué esperar y cuánto tarda, y lo cubre Trivy/Sonar para la demo inmediata.
- **S-4:** Para que el escenario 8b rompa el gate, la dependencia debe terminar **dentro de la imagen** (Trivy escanea la imagen, no el `pom.xml`). Se usará una dependencia con CVE CRITICAL conocido y verificado al momento de implementar (por ejemplo una versión antigua de `log4j-core` o `snakeyaml`), y se confirmará con Trivy local antes de documentarla.
- **S-5:** SonarQube Community no analiza ramas ni PRs (eso es de Developer Edition). Se analiza la rama del job. Sus **quality gates** pueden usarse, pero la reacción a una dependencia vulnerable en Sonar es limitada (Community no hace SCA). Se documentará con honestidad: Sonar detecta problemas de código, no CVEs de dependencias.
- **S-6:** Máquina local de desarrollo: hay Java 24, Docker y Python; **no hay Maven** instalado. Se usará **Maven Wrapper** (`mvnw`) generado con el proyecto. Para verificar Java 21 se usará Docker o el JDK 21 de CI.
- **S-7:** Los scripts Bash de demo requieren `git`; en Windows se ejecutan en Git Bash o WSL. `gh` (GitHub CLI) no está instalado en esta máquina, por lo que los scripts usarán `git push` e imprimirán el enlace para abrir el PR; si `gh` existe, lo usarán para abrirlo automáticamente.
- **R-1:** Los workflows no se pueden ejecutar localmente con fidelidad total. La verificación real ocurre al hacer push a GitHub. Localmente se validará lo posible: `mvn verify`, `docker build`, Trivy, `terraform validate`, `actionlint` y el script Python.

## 9. Preguntas: resueltas con valores por defecto

Decisión del usuario: no pedir confirmaciones repetidas. P-2 a P-6 se asumen con su valor por defecto, y P-1 está confirmada (público). GitHub Advanced Security **no se usará** en el pipeline; se documenta solo como comparativa (RD-06). Como el repo es público, CodeQL sí funciona gratis y se mantiene junto a SonarQube.

Se conserva el texto original para trazabilidad:

- **P-1:** ~~¿El repo en GitHub será público?~~ **Resuelta: sí, público** (`github.com/miguelgrasso/platform-devsecops-demo`). Runner de 4 vCPU y 16 GB, CodeQL gratuito.
- **P-2:** Dado S-2, ¿aceptas que Gitleaks sea el que bloquea el secreto falso y TruffleHog `--only-verified` quede como control complementario? *(Por defecto: sí.)*
- **P-3:** ¿`iac-validate` debe bloquear `deploy-smoke`? *(Por defecto: sí.)*
- **P-4:** ¿Para la demo 8b quieres que el gate roto sea Trivy sobre la imagen? *(Por defecto: sí.)*
- **P-5:** ¿Nombre de la imagen y del paquete Java? *(Por defecto: `secure-api`, `com.example.secureapi`.)*
- **P-6:** ¿Quieres que, tras la aprobación, yo haga commits locales por tarea (sin push)? *(Por defecto: sí, sin push; el push lo haces tú.)*

---

## 10. Ampliación: plataforma agéntica (AEP)

> Aprobada por el usuario ("procede con todo hasta el final para tener la mayor madurez posible"). Referencia conceptual: el modelo de niveles y las 9 prácticas del playbook *Agent-first IDP* de platformengineering.org.

**Objetivo:** llevar el repo del nivel 0 (base determinista) al nivel más alto que se pueda alcanzar con seguridad sin cloud ni costo: nivel 1 (los agentes leen), nivel 2 (los agentes recomiendan y proponen cambios) y nivel 3 solo para una clase de cambio de bajo riesgo (actualizaciones menores de dependencias).

**Hecho que condiciona el diseño:** GitHub Models se retiró el 30/07/2026. No hay modelo de IA gratuito en Actions sin secretos. Por eso el motor de razonamiento es **pluggable**: reglas deterministas por defecto (gratis, reproducible y evaluable) y un modelo compatible con la API de OpenAI **opcional**, activado solo si el equipo configura un secreto propio.

| ID | Requisito | Aceptación |
|---|---|---|
| RA-01 Contratos legibles por máquina | `report.py --json` genera `platform-summary.json` con hallazgos normalizados y estado de jobs, con esquema versionado. | Esquema en `platform/schemas/`; tests. |
| RA-02 Estado confiable | `catalog-info.yaml` (formato Backstage) con dueño, ciclo de vida, controles y política de agentes. | Archivo válido en YAML; referenciado por el servidor MCP. |
| RA-03 Política como código y modos de confianza | `platform/agent-policy.json` define capacidades, agente, modo (`read`, `recommend`, `act`) y condiciones. `scripts/agent/policy.py` evalúa permitir o denegar con motivo. | Tests de decisiones permitidas y denegadas. |
| RA-04 Agente de triaje de seguridad (nivel 2) | En un PR con algún job fallido, un job lee los reportes y publica (o actualiza) **un** comentario con causa, riesgo y arreglo propuesto (incluido un cambio sugerido cuando aplica). | Demo 1: recomienda revocar, rotar y quitar el archivo. Demo 2: propone `log4j-core` ≥ 2.17.0. |
| RA-05 Agente de dominio Kubernetes (nivel 2) | Si `deploy-smoke` falla, se guarda un diagnóstico estructurado y el agente explica la causa probable (ImagePullBackOff, CrashLoopBackOff, Pod Security, OOMKilled...). | Tests con fixtures. |
| RA-06 Agente de dependencias (nivel 3, bajo riesgo) | Los PRs de Dependabot de parche o menor en ecosistemas permitidos se marcan para *auto-merge* solo si la política lo permite y todos los checks requeridos pasan. Las actualizaciones mayores, nunca. | Tests de política; workflow `dependabot-automerge.yml`. |
| RA-07 Identidad y mínimo privilegio del agente | Cada agente corre en su propio job con sus permisos (`pull-requests: write` solo donde comenta). Sin acceso a secretos salvo el opcional del modelo. Nunca en PRs de forks. | Revisión del workflow. |
| RA-08 Entrada controlada (nivel 1) | Servidor MCP local de **solo lectura** (Python, biblioteca estándar) con herramientas: catálogo, estado del pipeline, hallazgos, política y triaje. | Tests por stdio. |
| RA-09 Evals | Tareas de referencia (*golden tasks*) con entradas fijas y resultados esperados para cada agente y para la política. Workflow `platform-selftest.yml` las ejecuta junto a los tests de los scripts, actionlint y shellcheck. Falla si la tasa de acierto es menor que 100 %. | Run en verde. |
| RA-10 Auditoría | Cada ejecución de un agente deja `agent-audit.json` (agente, capacidad, modo, decisión, motor, modelo) y una sección en el resumen del run. | Artifact presente. |
| RA-11 Defensa ante prompt injection | Al modelo opcional solo se le pasan campos estructurados (regla, CVE, paquete, versión, archivo, línea), nunca código ni contenido del PR. La salida del modelo solo se publica como texto marcado como "generado por IA"; nunca se ejecuta. | Revisión y test. |
| RA-12 Agente en el IDE | Hook de Kiro que, al guardar `pom.xml`, `Dockerfile`, `k8s/` o `terraform/`, pide al agente revisar el cambio contra los controles en modo recomendar. | Archivo en `.kiro/hooks/`. |
| RA-13 Documentación | `docs/15-plataforma-agentica.md` (cinco secciones), README, glosario, decisiones y FAQ actualizados. | Revisión. |
| RA-14 Dependabot | Ignorar subidas mayores de las imágenes base (Java 21 es requisito). | `dependabot.yml`. |

**Fuera de alcance de la ampliación:** nivel 4 (autonomía completa), telemetría con OpenTelemetry (observabilidad ya estaba fuera de alcance), clúster Kubernetes persistente y Backstage desplegado.
