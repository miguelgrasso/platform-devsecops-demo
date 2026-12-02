# 01. Arquitectura

## Qué es

Un repositorio de referencia que recorre el flujo completo de una aplicación con controles de seguridad automatizados, sin ningún costo de cloud:

```mermaid
flowchart LR
  dev[Desarrollador] -->|git push / PR| gh[GitHub]
  gh --> ci[ci.yml<br/>6 líneas]
  ci -->|uses| sp[secure-pipeline.yml<br/>reutilizable]

  subgraph runner[Runners de GitHub Actions, en paralelo]
    t[test<br/>mvn verify]
    s[secrets<br/>Gitleaks + TruffleHog]
    sa[sast<br/>CodeQL + SonarQube]
    n[nexus<br/>proxy + deploy]
    b[build-scan<br/>Docker + Trivy]
    i[iac-validate<br/>Terraform + Trivy config]
    d[deploy-smoke<br/>kind]
    r[report<br/>resumen]
  end

  sp --> t & s & sa & n & i
  t --> b
  s & sa & b & i & n --> d
  d --> r
```

Componentes:

| Pieza | Ubicación | Documento |
|---|---|---|
| API Quarkus (`/health`, `/items`) | `src/`, `pom.xml` | `02-api-quarkus.md` |
| Imagen endurecida | `Dockerfile` | `03-docker.md` |
| Pipeline reutilizable y consumidor | `.github/workflows/` | `04-github-actions-reusable.md` |
| Secretos | job `secrets`, `.gitleaks.toml`, `.gitleaksignore` | `05-secretos-gitleaks-trufflehog.md` |
| Dependencias | `.github/dependabot.yml` | `06-dependencias-dependabot.md` |
| SAST | job `sast`, `scripts/sonar-*.sh`, `scripts/sarif_gate.py` | `07-sast-codeql-sonarqube.md` |
| Repositorio de artefactos | job `nexus`, `scripts/nexus-setup.sh` | `08-nexus.md` |
| Escaneo de imagen e IaC | jobs `build-scan`, `iac-validate`, `scripts/trivy.sh` | `09-trivy-imagenes-e-iac.md` |
| Infraestructura AWS (solo validada) | `terraform/` | `10-terraform-aws.md` |
| Kubernetes | `k8s/`, `scripts/smoke-test.sh` | `11-kubernetes-kind.md` |
| Resumen | job `report`, `scripts/report.py` | `04-github-actions-reusable.md` |
| Demo | `docs/demo/` | `12-demo-paso-a-paso.md` |

## Por qué está aquí

Para que cualquier persona entienda **cómo encajan** los controles antes de entrar en cada uno. Cada control mitiga un riesgo en una fase distinta del SSDLC; juntos forman defensa en profundidad: si uno falla o no aplica, otro lo cubre (por ejemplo, SonarQube no ve dependencias vulnerables, pero Trivy sí).

## Cómo funciona

### Recorrido de un cambio

1. Un desarrollador abre un PR. `ci.yml` se dispara y llama a `secure-pipeline.yml`.
2. Cinco jobs arrancan en paralelo en máquinas separadas: `test`, `secrets`, `sast`, `nexus`, `iac-validate`.
3. Cuando `test` termina, `build-scan` construye la imagen y la escanea.
4. Si los cinco anteriores y `build-scan` pasan, `deploy-smoke` despliega **la misma imagen escaneada** en un kind y comprueba `/health`.
5. `report` siempre se ejecuta y deja una tabla de estado y hallazgos en el resumen del run.

### Controles por fase del SSDLC

| Fase | Control | Riesgo que mitiga |
|---|---|---|
| Diseño / configuración | Terraform validate + Trivy config; `securityContext` y Pod Security `restricted` | Infraestructura insegura por diseño (permisos excesivos, contenedores privilegiados). |
| Codificación | Gitleaks + TruffleHog | Credenciales expuestas en el repositorio. |
| Codificación / verificación | CodeQL + SonarQube | Vulnerabilidades y defectos en el código propio. |
| Dependencias (continuo) | Dependabot | Componentes con CVEs conocidos sin actualizar. |
| Construcción | Tests, Dockerfile endurecido | Regresiones; superficie de ataque de la imagen. |
| Empaquetado | Trivy image | CVEs en el SO base y librerías dentro de la imagen. |
| Publicación | Nexus (proxy + hosted) | Dependencias sin control; artefactos sin trazabilidad. |
| Despliegue | kind + smoke test | Imagen que no arranca con las restricciones de seguridad. |
| Transversal | Permisos mínimos, versiones fijadas | Abuso del token de CI; ataques a la cadena de suministro. |

### Recursos del runner

Verificado: SonarQube usa 2,35 GB de RAM y tarda 96 s en arrancar. Nexus, con el heap limitado, usa 1 GB. Van en jobs distintos, así que nunca comparten máquina. En un repo público (4 vCPU, 16 GB) sobra margen; en uno privado (2 vCPU, 7 GB) también caben, cada uno en su job.

## Cómo probarlo

Ver el paso a paso del `README.md` y `12-demo-paso-a-paso.md`. Para ver el grafo real: pestaña *Actions* → cualquier run de `ci`.

## Errores comunes

| Confusión | Aclaración |
|---|---|
| "Los jobs se ejecutan en orden" | No: los que no tienen `needs` corren en paralelo, cada uno en su máquina. |
| "deploy-smoke despliega en producción" | Despliega en un kind efímero dentro del runner. No hay cloud. |
| "Terraform crea recursos en AWS" | Solo se valida y escanea. Nunca `plan` ni `apply`. |
| "El artefacto de Nexus queda disponible" | Nexus es efímero: el artefacto se publica y verifica dentro del job y desaparece con él. Ver `decisiones.md`. |
| "`iac-validate` y `nexus` no son gates" | No están en la lista formal de gates, pero `deploy-smoke` también depende de ellos: si fallan, no se despliega. |
