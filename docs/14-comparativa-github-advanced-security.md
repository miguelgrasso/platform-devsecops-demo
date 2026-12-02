# 14. Comparativa: este repositorio frente a GitHub Advanced Security

## Qué es

**GitHub Advanced Security (GHAS)** es el conjunto de funciones de seguridad de pago de GitHub. Desde 2025 se vende en dos productos separados:

| Producto | Incluye | Precio de lista* |
|---|---|---|
| **GitHub Secret Protection** | Secret scanning, push protection, secretos detectados por IA, patrones propios, *bypass* delegado, campañas, security overview. | 19 USD por committer activo al mes |
| **GitHub Code Security** | Code scanning (CodeQL), Copilot Autofix, dependency review, reglas de auto-triage de Dependabot, campañas, security overview. | 30 USD por committer activo al mes |

\* Fuente: [github.com/security/plans](https://github.com/security/plans), consultada al escribir este documento. Requiere plan GitHub Team o Enterprise. **Verifica precios y condiciones vigentes antes de decidir.**

Este documento compara lo que hace este repositorio (gratis) con lo que haría GHAS, y qué cambiaría en el pipeline.

## Por qué está aquí

Este repositorio es **público** y no usa GHAS. Muchas organizaciones trabajan con repos **privados**, donde varias de las funciones gratuitas de un repo público dejan de serlo. Esta comparativa sirve para decidir qué conservar, qué sustituir y qué cuesta cada opción.

## Cómo funciona

### Qué es gratis según el tipo de repositorio

Según la [documentación oficial](https://docs.github.com/en/get-started/learning-about-github/about-github-advanced-security):

| Función | Repo público sin GHAS | Repo privado sin GHAS | Con GHAS (público o privado) |
|---|---|---|---|
| Code scanning (CodeQL) | Sí | **No** | Sí |
| Secret scanning (alertas) | Sí | **No** | Sí |
| Push protection | Sí | **No** | Sí |
| Dependency review | No | No | Sí |
| Patrones de secretos propios | No | No | Sí |
| Security overview (organización) | No | No | Sí |
| Dependency graph y Dependabot alerts | Sí (todos los planes) | Sí (todos los planes) | Sí |

### Comparación control por control

| Necesidad | Este repo (público, gratis) | Con GHAS | Diferencia clave |
|---|---|---|---|
| **SAST** | CodeQL en el workflow (gratis por ser público) + SonarQube Community efímero. Gate con `sarif_gate.py` y Quality Gate. | Code scanning con CodeQL, alertas en PRs, **Copilot Autofix** propone el arreglo. | En un repo **privado** sin GHAS, CodeQL no está disponible: quedaría solo SonarQube. |
| **Secretos** | Gitleaks + TruffleHog en CI: detectan **después** del push. | Secret scanning + **push protection**: bloquea el `git push` **antes** de que el secreto llegue a GitHub. Patrones de socios con validación y patrones propios. | La diferencia más importante: con push protection el secreto nunca entra en el historial remoto. En CI, ya está dentro y hay que revocarlo igual. |
| **Dependencias en PRs** | Trivy sobre la imagen (gate) + Dependabot alerts sobre `main`. | **Dependency review**: comenta el PR con las dependencias nuevas vulnerables y puede bloquearlo, antes de construir nada. | Trivy necesita construir la imagen (~2 min); dependency review es inmediato. Trivy ve además el SO base; dependency review no. |
| **Visión central** | `report.py` en el resumen de cada run. | **Security overview**: riesgo por repo y equipo, tendencias, campañas de remediación. | El resumen de este repo es por run; GHAS da una vista de toda la organización. |
| **Calidad de código** | SonarQube (bugs, code smells, duplicación). | No es su foco. | GHAS no sustituye a SonarQube en calidad. |
| **Costo (equipo de 10 committers)** | 0 | (19 + 30) × 10 = 490 USD/mes con ambos productos | Precio de lista; verificar. |

### Qué cambiaría en el pipeline con GHAS

| Cambio | Detalle |
|---|---|
| Activar push protection | *Settings > Code security > Push protection*. Primera línea de defensa. |
| Mantener Gitleaks en CI | Push protection se puede saltar con justificación (*bypass*), y no ve secretos que entraron antes de activarlo. Gitleaks en CI sigue siendo la red de seguridad. TruffleHog podría retirarse si se confía en la validación de secret scanning. |
| Añadir dependency review | Un job en PRs con `actions/dependency-review-action` y `fail-on-severity: high`. Complementa a Trivy, no lo sustituye. |
| CodeQL en repos privados | El job `sast` funcionaría igual; solo cambia que hace falta la licencia. |
| Security overview | Sustituye la necesidad de agregar resultados por fuera; `report.py` seguiría siendo útil por run. |
| Permisos | Sin cambios: `security-events: write` en `sast`. |

### Qué se gana y qué se pierde

**Con este repositorio (sin GHAS):**
- ✅ Costo cero en repos públicos, herramientas abiertas y portables a otro sistema de CI.
- ✅ Control total de versiones y configuración (imágenes fijadas por digest).
- ❌ Los secretos se detectan **después** de subirlos.
- ❌ En repos privados se pierde CodeQL.
- ❌ Sin vista central de riesgo.

**Con GHAS:**
- ✅ Push protection: previene en lugar de detectar.
- ✅ Dependency review en el PR, Copilot Autofix, security overview.
- ✅ Menos piezas que mantener (no hay que fijar imágenes de herramientas).
- ❌ Costo por committer activo, y dependencia de GitHub.
- ❌ No cubre calidad de código (SonarQube sigue haciendo falta) ni el escaneo del SO de la imagen (Trivy sigue haciendo falta).

**Recomendación práctica:** en repos públicos, activar las funciones gratuitas de GitHub (secret scanning y push protection ya están disponibles) **además** de este pipeline. En repos privados, evaluar primero **Secret Protection** (el riesgo de secretos es el más frecuente y push protection es la mejora más grande) y mantener Trivy y SonarQube en cualquier caso.

## Cómo probarlo

En este repo público, sin pagar nada:

1. *Settings > Code security*: activar **Secret scanning** y **Push protection**.
2. En una rama local, intenta hacer push de un token con formato de GitHub (`ghp_` + 36 caracteres). GitHub rechaza el push con `GH013: Repository rule violations found ... Push cannot contain secrets` (push protection solo bloquea patrones de proveedores que puede reconocer; la clave falsa de la demo puede no ser bloqueada). Borra la rama local después.
3. Compara con el escenario 1 de la demo: allí el secreto **sí** llega a GitHub y es el pipeline quien lo detecta.

## Errores comunes

| Situación | Aclaración |
|---|---|
| "Con GHAS ya no necesito Gitleaks" | Push protection se puede saltar con *bypass* y no revisa el historial anterior a su activación. Mantener un escaneo en CI es barato. |
| "Dependency review sustituye a Trivy" | Dependency review mira el manifiesto (`pom.xml`). Trivy mira la imagen final, incluido el sistema operativo base. |
| "CodeQL es gratis" | Solo en repos públicos. En privados requiere Code Security. |
| "Push protection bloqueará la demo del secreto falso" | Solo bloquea patrones de proveedores que reconoce. La clave falsa de la demo puede no coincidir. La demo está pensada para el pipeline. |
| Precios de este documento | Pueden haber cambiado. Consultar [github.com/security/plans](https://github.com/security/plans). |
