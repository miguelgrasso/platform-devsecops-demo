# 10. Terraform (AWS): validar sin desplegar

## Qué es

`terraform/` contiene un módulo raíz mínimo de AWS que describe lo que haría falta para publicar la imagen en un registro de AWS:

| Recurso | Para qué |
|---|---|
| `aws_ecr_repository.app` | Registro de imágenes, tags inmutables, escaneo al subir y cifrado KMS propio. |
| `aws_kms_key.ecr` | Clave de cifrado con rotación automática. |
| `aws_iam_openid_connect_provider.github` | Permite que AWS confíe en los tokens OIDC de GitHub Actions. |
| `aws_iam_role.pipeline` + `aws_iam_role_policy.push` | Rol que **solo** este repo y esta rama pueden asumir, con permiso **solo** para subir imágenes a **ese** ECR. |

Archivos: `versions.tf` (versiones y provider), `variables.tf`, `main.tf`, `outputs.tf`, `.terraform.lock.hcl` (hashes del provider).

**El pipeline nunca ejecuta `plan` ni `apply`.** No hay credenciales de AWS en ningún lugar.

## Por qué está aquí

La infraestructura también es código y también puede tener fallos de seguridad: un bucket público, un rol con `*:*`, un registro sin cifrar. Detectarlos **en el PR**, antes de que existan en la nube, es mucho más barato que corregirlos después. Este módulo muestra:

- Cómo se ve un rol de **mínimo privilegio** para CI.
- Cómo usar **OIDC** en lugar de claves de acceso de larga duración guardadas como secretos.
- Cómo validar y escanear IaC sin cuenta de AWS ni costo.

## Cómo funciona

El job `iac-validate` ejecuta, sin credenciales:

| Paso | Qué comprueba | Contacta a AWS |
|---|---|---|
| `terraform fmt -check -recursive` | Formato canónico. Falla si alguien no ejecutó `terraform fmt`. | No |
| `terraform init -backend=false` | Descarga el provider (verificando los hashes del lock). No configura estado remoto. | No (solo el registry de Terraform) |
| `terraform validate` | Sintaxis, tipos, referencias entre recursos y `validation` de variables. | No |
| `trivy config terraform/` | Malas configuraciones de seguridad conocidas (reglas AVD-AWS-*). | No |

Decisiones de seguridad del código:

- **Tags inmutables** en ECR: una versión publicada no se puede sustituir.
- **Política de confianza** con dos condiciones: `aud = sts.amazonaws.com` y `sub = repo:miguelgrasso/platform-devsecops-demo:ref:refs/heads/main`. Un fork o una rama de PR no pueden asumir el rol.
- **`ecr:GetAuthorizationToken` con `Resource: "*"`**: AWS no permite acotarlo a un recurso. Es la única acción con comodín; el resto está limitado al ARN del repositorio. Trivy 0.77 no lo marca; si en una versión futura lo hiciera, se silencia en `.trivyignore` con la justificación (ver `preguntas-frecuentes.md`).
- **Sin backend**: no hay estado que proteger porque no se aplica.

## Cómo probarlo

Con Docker (no hace falta instalar Terraform):

```bash
docker run --rm -v "$PWD/terraform:/tf" -w /tf hashicorp/terraform:1.17.2 fmt -check -recursive -diff
docker run --rm -v "$PWD/terraform:/tf" -w /tf --entrypoint sh hashicorp/terraform:1.17.2 \
  -c "terraform init -backend=false -input=false && terraform validate"
docker run --rm -v "$PWD:/w" aquasec/trivy:0.77.0 config --severity HIGH,CRITICAL --exit-code 1 /w/terraform
```

Resultado esperado: `Success! The configuration is valid.` y Trivy sin hallazgos (56 comprobaciones superadas al escribir esto).

Para ver el escaneo en acción, cambia `image_tag_mutability` a `"MUTABLE"` o quita `encryption_configuration` y vuelve a ejecutar Trivy.

## Errores comunes

| Síntoma | Causa | Solución |
|---|---|---|
| `fmt -check` falla con código 3 | Archivo sin formatear. | `terraform fmt -recursive` y commit. |
| `No valid credential sources found` | Alguien ejecutó `plan`/`apply`. | No es necesario: el pipeline solo valida. |
| `Inconsistent dependency lock file` | Cambió la versión del provider sin actualizar el lock. | `terraform init -upgrade` y commit del `.terraform.lock.hcl`. |
| Error de `validation` en `project_name` | Nombre con mayúsculas o caracteres no válidos para ECR. | Usar minúsculas. |
| `AssumeRoleWithWebIdentity` denegado (si algún día se aplica) | El `sub` no coincide (otra rama, PR o environment). | Ajustar `github_branch` o la condición `sub`. |
