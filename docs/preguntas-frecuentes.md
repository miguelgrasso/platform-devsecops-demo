# Preguntas frecuentes

## ¿Cómo agrego un control nuevo al pipeline?

Ejemplo: escaneo de licencias o un linter de Dockerfile.

1. **Decide si es gate o informativo.** Un gate debe tener un criterio claro (código de salida distinto de 0) y pocos falsos positivos; si no, se acabará desactivando.
2. **Fija la versión.** Imagen Docker por digest (`docker buildx imagetools inspect <imagen:tag>` da el digest) o action por tag mayor (oficial) / SHA (terceros). Añádela a `env:` del workflow.
3. **Elige el job.** Si escanea código fuente, en `sast` o `secrets`; si escanea la imagen, en `build-scan`; si es independiente, crea un job nuevo con `permissions: contents: read`.
4. **Si es un gate**, añade el job a `needs:` de `deploy-smoke` y a `needs:` de `report`, y una línea `--job "nombre=${{ needs.nombre.result }}"` en el paso del resumen.
5. **Si produce SARIF o JSON de Trivy**, súbelo como artifact con nombre `reports-<algo>`: `report.py` lo incluirá en la tabla automáticamente.
6. **Comenta cada paso** en español: qué hace y por qué.
7. **Documenta**: fila en la tabla de controles del `README.md` y un `docs/NN-tema.md` con las cinco secciones (Qué es / Por qué está aquí / Cómo funciona / Cómo probarlo / Errores comunes).
8. **Valida** con `actionlint` y abre un PR: el pipeline se prueba a sí mismo con la versión del PR.

## ¿Cómo silencio un falso positivo con justificación?

Regla general: **la excepción más estrecha posible, con motivo, responsable y fecha de revisión, en un PR revisado por otra persona.** Nunca desactivar una regla entera ni bajar el umbral del gate.

| Herramienta | Dónde | Ejemplo |
|---|---|---|
| **Gitleaks** (valor nuevo) | Comentario en la misma línea | `token = "valor-de-test"  # gitleaks:allow (fixture de test, no es credencial)` |
| **Gitleaks** (patrón) | `.gitleaks.toml`, `[[allowlists]]` con `targetRules` y `regexes` | Ver la excepción de `curl -u` con variables en este repo. |
| **Gitleaks** (hallazgo en el historial) | `.gitleaksignore`, huella `commit:archivo:regla:línea` (sale en el log de Gitleaks como `Fingerprint`) | Ver `.gitleaksignore` de este repo. |
| **Trivy** (CVE) | `.trivyignore` en la raíz | Bloque de abajo. |
| **Trivy** (misconfig) | `.trivyignore` con el ID (`AVD-AWS-0057`) o anotación en el recurso (`#trivy:ignore:AVD-AWS-0057`) | En Terraform, encima del recurso. |
| **CodeQL** | *Security > Code scanning* → alerta → *Dismiss alert* (motivo + comentario) | El gate lee el SARIF del run: además hay que corregir el código o excluir la consulta en una configuración de CodeQL, con justificación. |
| **SonarQube** | Marcar *Won't fix* / *False positive* en la interfaz, o `// NOSONAR` en la línea con comentario | En la instancia efímera la marca se pierde: usar `// NOSONAR (motivo)` en el código. |

Ejemplo de `.trivyignore`:

```text
# CVE-2026-00000 en libfoo: solo afecta al modo servidor, que la imagen no usa.
# Responsable: equipo-plataforma. Ticket: SEC-123. Revisar: 2027-03-01
CVE-2026-00000
```

Revisa las excepciones periódicamente: una excepción sin fecha se convierte en deuda permanente.

## ¿Qué hago si se expone un secreto REAL?

Orden estricto. **El paso 1 es el único que de verdad protege**; los demás limpian.

1. **Revocar o rotar el secreto inmediatamente** en el sistema que lo emitió (consola de AWS, *GitHub > Settings > Developer settings*, proveedor de base de datos...). Asume que ya está comprometido: en un repo público hay bots que encuentran claves de AWS en minutos. Borrar el commit **no** sirve: el valor ya fue visto.
2. **Sustituirlo** por uno nuevo guardado donde corresponde: *GitHub Secrets*, un gestor de secretos (AWS Secrets Manager, Vault) o, mejor, eliminar la necesidad del secreto (OIDC, como el rol de `terraform/`).
3. **Investigar el uso**: registros del proveedor (CloudTrail en AWS, *audit log* en GitHub) desde la fecha del commit. ¿Se usó la credencial? ¿Desde dónde?
4. **Limpiar el historial**, una vez revocado:
   - Con [`git filter-repo`](https://github.com/newren/git-filter-repo) (recomendado sobre `filter-branch`): `git filter-repo --replace-text reemplazos.txt`, donde `reemplazos.txt` contiene `valor-secreto==>REMOVED`.
   - `git push --force` de las ramas afectadas. **Coordinar con el equipo**: todos deben volver a clonar; un clon viejo puede reintroducir el commit.
   - Pedir a GitHub Support que purgue las vistas en caché y las referencias de PRs (`refs/pull/*`), que el `force push` no elimina.
5. **Registrar el incidente** y la causa raíz (¿por qué no lo frenó push protection o un hook de pre-commit?), y añadir el control que falte.

Para evitarlo: activar *push protection* (gratis en repos públicos), usar `gitleaks` como hook de pre-commit en local, y no guardar secretos en archivos dentro del repositorio (`.env` está en `.gitignore`).

## ¿Cómo uso el pipeline desde otro repositorio?

Crea `.github/workflows/ci.yml` en tu repo:

```yaml
on: { push: { branches: [main] }, pull_request: {} }
permissions: { contents: read, security-events: write }
jobs:
  ci:
    uses: miguelgrasso/platform-devsecops-demo/.github/workflows/secure-pipeline.yml@main
    with: { image-name: mi-api, java-version: "21" }
```

Y cumple el contrato de `04-github-actions-reusable.md` (pom + mvnw, Dockerfile, `k8s/` con recursos llamados `mi-api`). Para estabilidad, usa un tag (`@v1` y `pipeline-ref: v1`) en lugar de `@main`.

## ¿Cómo actualizo las versiones de las herramientas?

Dependabot actualiza el `pom.xml`, el `Dockerfile`, las actions y Terraform. **No** actualiza las imágenes de `env:` del workflow ni la del service de SonarQube. Para esas, una vez al mes:

```bash
docker buildx imagetools inspect aquasec/trivy:<nueva-versión>    # copia el Digest
```

Cambia tag y digest en `secure-pipeline.yml` (y en `scripts/trivy.sh` para Trivy), abre un PR y deja que el pipeline lo valide.

## ¿Por qué falla `main` si nadie cambió nada?

Casi siempre es Trivy: se publicó un CVE nuevo (con parche) para un paquete de la imagen base. Es el control funcionando. Opciones: reconstruir (el `apk upgrade` del Dockerfile toma el parche), aceptar el PR de Dependabot que sube el digest de la imagen base o, si no hay parche aplicable, una excepción justificada en `.trivyignore`.

## ¿Puedo ejecutar el pipeline en local?

No con fidelidad total (GitHub Actions no corre en local), pero cada pieza sí: cada documento tiene una sección *Cómo probarlo* con los comandos. Para la sintaxis del workflow: `docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint:1.7.12`.
