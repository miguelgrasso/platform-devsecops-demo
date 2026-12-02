# 12. Demo paso a paso (menos de 10 minutos)

## Qué es

Un guion para mostrar el pipeline en funcionamiento: un run en verde y dos PRs que los gates bloquean. Los scripts están en `docs/demo/`:

| Script | Qué hace | Gate que debe romper |
|---|---|---|
| `01-secreto-falso.sh` | Rama `demo/secreto-falso` con una clave de AWS **falsa** en `demo-credentials.env` + PR. | `secrets` (Gitleaks) |
| `02-dependencia-vulnerable.sh` | Rama `demo/dependencia-vulnerable` que añade `log4j-core` 2.14.1 (Log4Shell) al `pom.xml` + PR. | `build-scan` (Trivy) |
| `99-limpieza.sh` | Cierra los PRs, borra las ramas y verifica que `main` está limpio. | |
| `lib.sh` | Funciones comunes (no se ejecuta solo). | |

## Por qué está aquí

Un control de seguridad que nunca se ha visto fallar no inspira confianza. La demo prueba los criterios de aceptación con hechos: el pipeline pasa con código limpio y se detiene con un secreto o una dependencia vulnerable, sin que llegue a desplegarse.

## Cómo funciona

Los scripts:
- Parten de `main` actualizado y exigen un árbol de trabajo limpio.
- Nunca modifican `main`: todo ocurre en ramas `demo/*`.
- Piden confirmación antes de hacer `push` (o `DEMO_YES=1` para no preguntar).
- Abren el PR con GitHub CLI (`gh`) si está instalado; si no, imprimen la URL para abrirlo con un clic.

## Cómo probarlo

### Preparación (una sola vez, ~2 min)

1. Repo publicado en GitHub (público) con este contenido en `main`.
2. *Settings > Code security*: activar **Dependabot alerts** y **Dependabot security updates**. Comprobar que **CodeQL default setup** está **desactivado** (este repo usa el workflow).
3. Bash disponible: Linux/macOS, o en Windows **Git Bash** o WSL.
4. Opcional: `gh auth login` para que los PRs se abran solos.
5. Lanzar los dos escenarios **antes** de presentar (cada run tarda 7 a 9 min), y tener abierto el último run de `main` en verde.

```bash
DEMO_YES=1 bash docs/demo/01-secreto-falso.sh
DEMO_YES=1 bash docs/demo/02-dependencia-vulnerable.sh
```

### Guion (~8 min)

| Min | Qué mostrar | Dónde |
|---|---|---|
| 0-1 | El flujo y la tabla de controles. | `README.md` |
| 1-2 | `ci.yml` (6 líneas) y la idea de pipeline reutilizable. | `.github/workflows/ci.yml` |
| 2-4 | **Run en verde de `main`**: grafo de 8 jobs, resumen con tablas de hallazgos y artefacto publicado en Nexus. | *Actions* → último run de `main` |
| 4-6 | **PR del secreto falso**: `secrets` en rojo, `deploy-smoke` *skipped*. Abrir el paso Gitleaks. | PR "DEMO: secreto falso" |
| 6-8 | **PR de la dependencia vulnerable**: `build-scan` en rojo, tabla de Trivy con `CVE-2021-44228`; `sast` en verde y por qué. | PR "DEMO: dependencia vulnerable" |
| 8-9 | Limpieza. | `bash docs/demo/99-limpieza.sh` |

### Qué se ve en cada escenario

**Escenario 1: secreto falso**

```text
Finding:     AWS_ACCESS_KEY_ID=REDACTED
Secret:      REDACTED
RuleID:      aws-access-token
File:        demo-credentials.env
WRN leaks found: 1
```

- `secrets` ❌ (Gitleaks). TruffleHog ✅ con `verified_secrets: 0`: la clave es falsa y AWS la rechaza. Es el comportamiento esperado (ver `05-secretos-gitleaks-trufflehog.md`).
- `deploy-smoke` ⏭️ *skipped*.
- `test`, `sast`, `build-scan`, `nexus`, `iac-validate`: ✅ (el código es el mismo de `main`).

**Escenario 2: dependencia vulnerable** (resultado medido en local con la imagen construida):

```text
Java (jar)
Total: 3 (HIGH: 1, CRITICAL: 2)
org.apache.logging.log4j:log4j-core  CVE-2021-44228  CRITICAL  2.14.1  →  2.15.0, 2.3.1, 2.12.2
                                     CVE-2021-45046  CRITICAL          →  2.16.0, 2.12.2, 2.3.1
                                     CVE-2021-45105  HIGH              →  2.12.3, 2.17.0, 2.3.1
```

Cómo reacciona cada control:

| Control | Reacción | Por qué |
|---|---|---|
| **Trivy** (`build-scan`) | ❌ Rompe el gate. | El jar vulnerable está en `/app/lib/main` de la imagen. |
| **SonarQube** (`sast`) | ✅ Pasa. | Analiza el código propio. La edición Community no hace análisis de dependencias (SCA). |
| **CodeQL** (`sast`) | ✅ Pasa. | El código no *usa* log4j; CodeQL busca flujos vulnerables en el código propio. |
| **Dependabot** | No comenta el PR. | Sus alertas se calculan sobre la rama por defecto. Si el cambio llegara a `main`, abriría una alerta en *Security > Dependabot* y un PR que sube a una versión corregida. |
| `deploy-smoke` | ⏭️ *skipped*. | Depende de `build-scan`. |

Para ver la reacción de Dependabot sin ensuciar `main`, hazlo en un **fork** propio: fusiona la rama allí y revisa *Security > Dependabot* a los pocos minutos.

### Limpieza

```bash
bash docs/demo/99-limpieza.sh
```

Salida esperada al final: `OK: main no contiene el secreto falso ni la dependencia vulnerable`. Es idempotente: se puede ejecutar aunque no haya nada que limpiar.

## Errores comunes

| Síntoma | Causa | Solución |
|---|---|---|
| `ERROR: hay cambios sin confirmar` | Árbol de trabajo con cambios. | `git stash` o commit antes de la demo. |
| `ERROR: la rama demo/... ya existe` | Demo anterior sin limpiar. | `bash docs/demo/99-limpieza.sh`. |
| `/bin/bash^M: bad interpreter` | Script con CRLF (Windows). | `.gitattributes` fuerza LF; volver a clonar o `git checkout -- docs/demo`. |
| El PR del secreto pasa `secrets` | Se cambió el valor por la clave de ejemplo de AWS (`AKIAIOSFODNN7EXAMPLE`), que Gitleaks permite. | Usar el script tal cual. |
| En el PR de la dependencia también falla `secrets` | Versión antigua del pipeline sin `--log-opts=HEAD`. | Actualizar `secure-pipeline.yml`. |
| No se abre el PR automáticamente | `gh` no instalado o no autenticado. | Abrir la URL que imprime el script. |
| El run tarda más de 10 min | Primera ejecución: descarga de imágenes y de la base de Trivy. | Lanzar los escenarios antes de la presentación. |
