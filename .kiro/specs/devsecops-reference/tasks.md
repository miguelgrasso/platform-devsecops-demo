# Tareas: Repositorio de referencia DevSecOps (SSDLC)

> **Estado:** T0 a T16 completadas y verificadas en local (ver `docs/decisiones.md`, sección "Cambios respecto a `design.md`"). T17 (ejecución real en GitHub Actions) pendiente del `git push`.

Reglas: un commit por tarea, con su documentación incluida. Commits locales; el `git push` lo haces tú. Cada tarea indica los requisitos que cubre y su verificación local.

Convención de commits: `tipo(ámbito): descripción en español` (por ejemplo `feat(api): agrega endpoints health e items`).

| # | Tarea | Cubre | Contenido | Verificación local |
|---|---|---|---|---|
| T0 | Base del repo | RNF-05 | `.gitignore`, `.editorconfig`, `.kiro/specs/*`, README mínimo (título y propósito). | `git status` limpio. |
| T1 | API Quarkus | RF-01, RD-02 | `pom.xml`, Maven Wrapper, `HealthResource`, `ItemsResource`, 3 tests, `docs/02-api-quarkus.md`. | `./mvnw verify` verde; `curl` a ambos endpoints. |
| T2 | Dockerfile endurecido | RF-02 | `Dockerfile`, `.dockerignore`, digests fijados, `docs/03-docker.md`. | `docker build`, correr, `docker inspect` (usuario, healthcheck). |
| T3 | Manifiestos k8s | RF-03 | `k8s/deployment.yaml`, `k8s/service.yaml` comentados, parte de `docs/11-kubernetes-kind.md`. | `trivy config k8s/` sin HIGH/CRITICAL; validación de esquema. |
| T4 | Terraform | RF-04 | `terraform/*.tf`, `.trivyignore` si procede, `docs/10-terraform-aws.md`. | `terraform fmt -check`, `validate`, `trivy config` (por Docker). |
| T5 | Script Python de reportes | RF-10 | `scripts/report.py`, `scripts/test_report.py`, fixtures, explicación en `docs/04`. | `python -m unittest`. |
| T6 | Reusable: esqueleto y `test` | RF-05 (a) | `secure-pipeline.yml` con inputs, permisos mínimos y job `test`; `docs/04-github-actions-reusable.md`. | `actionlint`. |
| T7 | Job `secrets` | RF-05 (b) | Gitleaks, TruffleHog, `.gitleaks.toml`, `docs/05-secretos-gitleaks-trufflehog.md`. | `actionlint`; Gitleaks local por Docker sobre el repo. |
| T8 | Job `sast` | RF-05 (c) | CodeQL, SonarQube service, `scripts/sonar-setup.sh`, `sonar-project.properties`, `docs/07-sast-codeql-sonarqube.md`. | `actionlint`, `shellcheck`; Sonar local con Docker y el script. |
| T9 | Job `nexus` | RF-05 (d), RF-09 | `scripts/nexus-setup.sh`, `distributionManagement`, job `nexus`, `docs/08-nexus.md`. | Nexus local con Docker, script y `mvn deploy` contra él. |
| T10 | Job `build-scan` | RF-05 (e) | build, Trivy (JSON, SARIF, gate), `docs/09-trivy-imagenes-e-iac.md` (parte imágenes). | Trivy local sobre la imagen. |
| T11 | Job `iac-validate` | RF-05 (f) | fmt, validate, Trivy config; completa `docs/09` y `docs/10`. | Igual que T4 y T3. |
| T12 | Job `deploy-smoke` | RF-05 (g) | `scripts/smoke-test.sh`, kind, completa `docs/11`. | Con kind local en Docker si es viable; si no, `shellcheck` y revisión. |
| T13 | Job `report` y dependencias entre jobs | RF-05 (h) | `needs`, `if: always()`, subida de artifacts. | `actionlint`. |
| T14 | `ci.yml` y Dependabot | RF-06, RF-07 | `ci.yml` de 6 líneas, `dependabot.yml`, `docs/06-dependencias-dependabot.md`. | `actionlint`; conteo de líneas. |
| T15 | Escenarios de demo | RF-08 | `docs/demo/01`, `02`, `99`, `docs/12-demo-paso-a-paso.md`. | `shellcheck`; Trivy local confirma CRITICAL de la dependencia; ejecución en seco. |
| T16 | Documentación transversal | RD-01, RD-02, RD-04, RD-05, RD-06 | `README.md` (Mermaid, tabla de controles, pasos), `01-arquitectura`, `13-glosario`, `14-comparativa-github-advanced-security`, `decisiones.md`, `preguntas-frecuentes.md`. | Revisión de enlaces; cada doc con las 5 secciones. |
| T17 | Verificación de extremo a extremo | CA-01 a CA-06 | Tú haces push a `main`; reviso logs; correcciones en commits pequeños; registro de tiempos y memoria en `decisiones.md`; prueba de los escenarios. | Ejecuciones reales en GitHub Actions. |

## Orden y dependencias
T0 → T1 → T2 → T3, T4, T5 (independientes) → T6 → T7, T8, T9, T10, T11 → T12 → T13 → T14 → T15 → T16 → T17.

## Qué necesito de ti durante la ejecución
- Antes de T17: un `git push origin main` y, en GitHub, activar en Settings → Actions que se permita ejecutar workflows (por defecto ya lo está) y, para CodeQL con subida a Code Scanning, habilitar Code scanning (gratis en repos públicos).
- Para T17, pegarme los logs de los jobs que fallen.
- Nada más. Los pasos de Dependabot y GHAS se documentan, no se ejecutan.

## Ampliación: plataforma agéntica (T18 a T27)

| # | Tarea | Cubre | Verificación |
|---|---|---|---|
| T18 | Especificación ampliada (este bloque) | | Revisión |
| T19 | Contratos y estado: `findings.py`, `report.py --json`, esquema, `catalog-info.yaml` | RA-01, RA-02 | Tests Python |
| T20 | Política como código: `agent-policy.json` + `policy.py` | RA-03 | Tests Python |
| T21 | Agente de triaje de seguridad y Kubernetes + job `agent-triage` | RA-04, RA-05, RA-07, RA-10, RA-11 | Tests con fixtures, actionlint, PRs de demo |
| T22 | Agente de dependencias (`dependabot-automerge.yml`) + ignorar mayores | RA-06, RA-14 | Tests de política, actionlint |
| T23 | Servidor MCP de solo lectura | RA-08 | Tests por stdio |
| T24 | Evals y `platform-selftest.yml` | RA-09 | Run en verde |
| T25 | Hook de Kiro | RA-12 | Archivo creado |
| T26 | Documentación de la ampliación | RA-13 | Cinco secciones, enlaces |
| T27 | Verificación en GitHub: run de `main`, PRs de demo con comentario del agente | todos | Runs reales |
