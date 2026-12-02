# Decisiones de diseño

Cada decisión indica qué se eligió, qué alternativas se descartaron y por qué. Las cifras marcadas como *medido* se obtuvieron ejecutando las herramientas en local durante la construcción del repositorio.

## D1. Nexus efímero en lugar de uno permanente

- **Elegido:** Nexus se levanta con `docker run` dentro del job `nexus` y se destruye al terminar.
- **Descartado:** un Nexus permanente (servidor propio o en cloud).
- **Por qué:** cero costo y cero mantenimiento (actualizaciones, copias de seguridad, usuarios). El demo es reproducible desde cero en cualquier fork.
- **Contrapartida:** el artefacto publicado **desaparece** con el job. Se demuestra el flujo (proxy, publicación, verificación por API), no el almacenamiento a largo plazo.
- **Para producción:** un Nexus (o Artifactory, GitHub Packages, AWS CodeArtifact) permanente; cambiar en el job la URL y tomar las credenciales de un secreto de GitHub o, mejor, por OIDC.

## D2. Terraform sin `apply` (ni `plan`)

- **Elegido:** `terraform fmt -check`, `init -backend=false`, `validate` y `trivy config`.
- **Descartado:** `terraform plan` contra una cuenta de AWS, o `apply` en una cuenta de pruebas.
- **Por qué:** sin cuenta cloud no hay costo, ni credenciales que proteger, ni recursos huérfanos. Los fallos de seguridad más comunes en IaC (comodines en IAM, cifrado ausente, tags mutables) se detectan sin aplicar nada.
- **Contrapartida:** no se detectan errores que solo aparecen al hablar con AWS (cuotas, nombres ya usados, permisos del propio rol).

## D3. Imágenes Docker de las herramientas en lugar de actions de terceros

- **Elegido:** Gitleaks, TruffleHog y Trivy se ejecutan desde su imagen oficial fijada por digest (`scripts/trivy.sh`, `env:` del workflow).
- **Descartado:** `gitleaks/gitleaks-action`, `trufflesecurity/trufflehog` action, `aquasecurity/trivy-action`.
- **Por qué:** una action se resuelve por tag, y un tag puede reapuntarse a código malicioso (incidente de `tj-actions/changed-files`, 2025). Un digest es inmutable. Además, `gitleaks-action` exige licencia para repositorios de organizaciones.
- **Contrapartida:** Dependabot no actualiza digests dentro de `env:`; hay que revisarlos a mano (ver FAQ).

## D4. Actions oficiales por tag mayor, de terceros por SHA

- **Elegido:** `actions/*` y `github/codeql-action` por tag mayor (`@v7`); `helm/kind-action` por SHA completo con comentario de versión.
- **Descartado:** SHA para todas.
- **Por qué:** legibilidad en una plantilla didáctica; las actions de GitHub tienen el mismo dueño que la plataforma. Dependabot propone las subidas.

## D5. SonarQube y Nexus en jobs separados

- **Elegido:** SonarQube como *service container* en `sast`; Nexus en `nexus`.
- **Descartado:** ambos en un mismo job.
- **Por qué:** cada job corre en su propia máquina. *Medido:* SonarQube 2,35 GB de RAM (arranque en 96 s), Nexus 1 GB con `-Xmx1g`. Juntos cabrían en un runner público (16 GB) y en uno privado (7 GB), pero separados se aíslan los fallos y corren en paralelo.
- **Alternativa si no cupieran:** reducir heap de SonarQube (`SONAR_WEB_JAVAOPTS`, `SONAR_CE_JAVAOPTS`, `SONAR_SEARCH_JAVAOPTS`) o hacer SonarQube opcional con un input y dejar CodeQL como único SAST. No fue necesario.

## D6. `SONAR_ES_BOOTSTRAP_CHECKS_DISABLE=true`

- **Elegido:** desactivar las comprobaciones de arranque de Elasticsearch en el SonarQube efímero.
- **Descartado:** ejecutar `sudo sysctl -w vm.max_map_count=262144` y arrancar SonarQube con `docker run` en un paso.
- **Por qué:** un *service container* arranca antes de los pasos, así que no se puede ajustar el kernel antes. Es aceptable para una instancia de un solo análisis; **no** para un servidor permanente.

## D7. Gitleaks bloquea el secreto falso; TruffleHog complementa

- **Elegido:** ambos, con `--only-verified` en TruffleHog como pide el enunciado.
- **Por qué:** TruffleHog `--only-verified` solo falla si la credencial funciona; una clave falsa nunca funciona. Gitleaks detecta por formato. Juntos: amplitud (Gitleaks) y certeza (TruffleHog).
- **Detalle:** Gitleaks permite la clave de ejemplo de AWS (`AKIAIOSFODNN7EXAMPLE`), por eso la demo usa otra con `DEMOFAKE`.

## D8. Gitleaks limitado al historial de `HEAD`

- **Elegido:** `--log-opts=HEAD`.
- **Descartado:** el comportamiento por defecto, que recorre todas las ramas descargadas.
- **Por qué:** con `fetch-depth: 0` el runner tiene todas las ramas. Mientras exista `demo/secreto-falso`, el run de `main` y cualquier otro PR fallarían. Con `HEAD` se analiza exactamente lo que se quiere fusionar (en un PR: `main` + sus commits). *Medido* en un clon de prueba.

## D9. Hallazgos históricos: `.gitleaksignore` en lugar de reescribir el historial

- **Contexto:** durante la construcción, el primer escaneo del propio repo encontró 4 hallazgos en commits locales: la clave falsa escrita completa en la documentación, una contraseña de ejemplo en un comando de la documentación de Nexus y la credencial pública `admin:admin` de SonarQube escrita literal.
- **Elegido:** corregir los archivos en un commit nuevo y aceptar las 4 huellas exactas en `.gitleaksignore`, cada una justificada.
- **Descartado:** reescribir el historial (`git filter-branch` / `git filter-repo`).
- **Por qué:** reescribir es destructivo. Ninguno de los valores es una credencial real. Si lo fuera, la respuesta correcta es otra (ver FAQ: revocar primero).

## D10. Excepción acotada para `curl -u` con variables

- **Elegido:** en `.gitleaks.toml`, permitir la regla `curl-auth-user` solo si el `usuario:contraseña` contiene `$`.
- **Por qué:** los scripts usan `curl -u "admin:$PASSWORD"`; la regla no distingue una variable de un valor. Un `curl -u admin:1234` literal se sigue detectando.

## D11. Trivy sobre la imagen como gate de dependencias vulnerables

- **Elegido:** el gate de la demo 2 es `build-scan` (Trivy image).
- **Descartado:** solo escanear el `pom.xml` (`trivy fs` o Dependabot).
- **Por qué:** se escanea lo que se despliega, incluido el SO base. *Medido:* la primera imagen tenía 9 HIGH en openssl/busybox que el `pom.xml` jamás habría revelado.

## D12. `apk upgrade` y sin gestor de paquetes en la imagen; Alpine en lugar de distroless

- **Elegido:** `eclipse-temurin:21-jre-alpine` + `apk upgrade` + `apk del apk-tools`.
- **Descartado:** distroless (sin shell).
- **Por qué:** se conserva BusyBox para el `HEALTHCHECK` (requisito) sin instalar `curl`. Distroless reduciría más la superficie, pero sin shell no hay `HEALTHCHECK` de Docker ni expansión de `JAVA_OPTS`.

## D13. `packaging jar` en lugar de `quarkus`

- **Elegido:** `<packaging>jar</packaging>` con los goals de Quarkus declarados.
- **Por qué:** con `quarkus` (lo que genera code.quarkus.io para Quarkus 4), el ciclo de vida no incluye `deploy`: `mvn deploy` terminaba en verde **sin publicar nada**. Detectado al probar contra Nexus.

## D14. Smoke test por el proxy de la API de Kubernetes

- **Elegido:** `kubectl get --raw /api/v1/namespaces/<ns>/services/<svc>:http/proxy/health`.
- **Descartado:** `kubectl port-forward` en segundo plano, Ingress o NodePort.
- **Por qué:** no deja procesos colgando ni abre puertos; usa la API autenticada de Kubernetes.

## D15. Namespace con Pod Security `restricted` y `kubectl apply -k`

- **Elegido:** `k8s/namespace.yaml` con `enforce: restricted` y `kustomization.yaml`.
- **Por qué:** Trivy marcaba `KSV-0110` (recursos en `default`). El namespace propio con Pod Security añade una segunda barrera: Kubernetes rechaza pods inseguros aunque alguien quite el `securityContext` (verificado en kind). Kustomize garantiza que el namespace se cree antes que el Deployment.

## D16. Contrato de reutilización

- **Elegido:** scripts descargados del repo del pipeline en `.pipeline/` (input opcional `pipeline-ref`); destino de `mvn deploy` por `-DaltSnapshotDeploymentRepository`; repositorios de Nexus con nombres genéricos (`ci-*`); `smoke-test.sh` parametrizado con `APP_NAME`.
- **Por qué:** un equipo que reutiliza el pipeline no tiene por qué copiar scripts, ni añadir `<distributionManagement>` a su pom, ni llamar a su app `secure-api`. El enunciado pedía los inputs `image-name` y `java-version`; `pipeline-ref` es opcional y tiene valor por defecto.

## D17. Workflow en un solo archivo

- **Elegido:** un `secure-pipeline.yml` con 8 jobs.
- **Descartado:** un reusable por control (secretos, SAST...) compuestos entre sí.
- **Por qué:** un archivo se lee de arriba abajo y se entiende entero; es más claro para una referencia didáctica. Para una plataforma grande, separar en reusables por control permitiría que cada equipo elija.

## Cambios respecto a `design.md`

| Diseño original | Implementado | Motivo |
|---|---|---|
| `kubectl apply -f k8s/` | `kubectl apply -k k8s/` + `namespace.yaml` | D15. |
| `port-forward` + `curl` | Proxy de la API de Kubernetes | D14. |
| Repositorios `maven-releases` / `maven-snapshots` | `ci-releases` / `ci-snapshots` / `ci-group` | D16. |
| `distributionManagement` en el pom | `-Dalt*DeploymentRepository` | D16. |
| `sonar-project.properties` | Propiedades `sonar.*` en el `pom.xml` | Con el escáner de Maven es lo idiomático. |
| Subir SARIF de Trivy a Code scanning | Solo JSON para el resumen | `build-scan` queda con `contents: read` (menos permisos). |
| Gitleaks por action o binario | Imagen Docker por digest | D3. |
