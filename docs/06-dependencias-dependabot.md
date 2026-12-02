# 06. Dependencias: Dependabot

## Qué es

[Dependabot](https://docs.github.com/es/code-security/dependabot) es un servicio de GitHub con tres funciones:

| Función | Qué hace | Dónde se configura |
|---|---|---|
| **Dependency graph** | Lista las dependencias del repo leyendo `pom.xml`, `Dockerfile`, workflows... | Activado por defecto en repos públicos. |
| **Dependabot alerts** | Avisa cuando se publica un CVE que afecta a una dependencia, en cuanto entra en la *GitHub Advisory Database*. | *Settings > Code security > Dependabot alerts*. |
| **Security updates** | Abre automáticamente un PR que sube la dependencia a la versión parcheada. | *Settings > Code security > Dependabot security updates*. |
| **Version updates** | Abre PRs periódicos con versiones nuevas, haya CVE o no. | `.github/dependabot.yml` (este repo). |

`.github/dependabot.yml` cubre cuatro ecosistemas, todos con frecuencia **semanal** (lunes):

| Ecosistema | Carpeta | Qué actualiza |
|---|---|---|
| `maven` | `/` | `pom.xml` (incluido el BOM de Quarkus). Menores y parches agrupados. |
| `docker` | `/` | Tags y digests de los `FROM` del `Dockerfile`. |
| `github-actions` | `/` | Versiones de actions en `.github/workflows/`. Agrupadas en un PR. |
| `terraform` | `/terraform` | Provider de AWS y `.terraform.lock.hcl`. |

## Por qué está aquí

La mayor parte del código que ejecuta la API no lo escribió el equipo: son dependencias. Cuando se publica una vulnerabilidad en una de ellas, el riesgo depende de **cuánto tarda el equipo en actualizar**. Dependabot reduce ese tiempo a "revisar y fusionar un PR", y ese PR pasa por todos los gates del pipeline, así que una actualización que rompe algo no llega a `main`.

Es un control **continuo**: actúa aunque nadie toque el repo. Trivy, en cambio, solo actúa cuando corre el pipeline.

## Cómo funciona

1. GitHub lee `dependabot.yml` al hacer push a la rama por defecto.
2. Cada lunes, para cada ecosistema, compara las versiones declaradas con las publicadas.
3. Abre PRs (agrupados donde hay `groups`) con etiquetas (`dependencias`, `java`...).
4. Cada PR dispara `ci.yml` → `secure-pipeline.yml` → todos los gates.
5. Independientemente del calendario, si llega un CVE que afecta al repo, **Dependabot alerts** lo muestra en *Security > Dependabot* y, si están activadas las *security updates*, abre el PR de inmediato.

**Límites conocidos:**
- No actualiza las imágenes de herramientas fijadas en `env:` del workflow (Gitleaks, Trivy, Nexus, SonarQube, nodo kind). Se revisan a mano (ver FAQ).
- Solo funciona en GitHub, no en local.
- En PRs de Dependabot, los secretos de Actions no están disponibles (este pipeline no usa ninguno, así que no le afecta).

## Cómo probarlo

1. En GitHub: *Settings > Code security* → activar **Dependabot alerts** y **Dependabot security updates**.
2. *Insights > Dependency graph > Dependabot*: muestra cada ecosistema y la fecha de la última comprobación. El botón **Check for updates** fuerza una comprobación sin esperar al lunes.
3. Escenario 2 de la demo (`docs/demo/02-dependencia-vulnerable.sh`): introduce una dependencia con CVE CRITICAL. Qué esperar de Dependabot:
   - Cuando la rama se **fusiona en `main`** (no antes: las alertas se calculan sobre la rama por defecto), aparece una alerta en *Security > Dependabot* en minutos.
   - Con *security updates* activadas, abre un PR que sube la versión.
   - En la demo **no se fusiona**: el gate de Trivy ya bloquea el PR. Lo que se muestra es que Trivy lo para antes de que Dependabot necesite actuar. Ver `12-demo-paso-a-paso.md`.

## Errores comunes

| Síntoma | Causa | Solución |
|---|---|---|
| No aparece ningún PR de Dependabot | Todo está al día, o aún no es lunes. | *Insights > Dependency graph > Dependabot* → *Check for updates*. |
| `Dependabot couldn't find a <ecosistema> file` | `directory` incorrecto. | `terraform` está en `/terraform`; el resto en `/`. |
| Demasiados PRs | Sin agrupar. | Usar `groups` (ya configurado para Maven y actions). |
| No hay alertas para una dependencia vulnerable en un PR | Las alertas se calculan sobre la rama por defecto. | Esperado. En PRs actúa Trivy (y, con GHAS, *dependency review*; ver `14-comparativa-github-advanced-security.md`). |
| Un PR de Dependabot rompe `build-scan` | La versión nueva trae otro CVE, o la imagen base tiene uno nuevo. | El gate funciona. Revisar el detalle de Trivy en el log. |
