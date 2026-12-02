# =============================================================================
# Recursos mínimos para que un pipeline publique imágenes en AWS:
#   1. Un repositorio ECR endurecido.
#   2. Un proveedor OIDC de GitHub y un rol IAM que solo GitHub Actions de
#      este repositorio y esta rama puede asumir, con permiso SOLO para
#      subir imágenes a ESE repositorio.
#
# Por qué OIDC: el pipeline obtiene credenciales temporales (minutos) sin
# guardar claves de acceso de AWS como secretos de GitHub. No hay nada que
# filtrar ni que rotar.
# =============================================================================

# Repositorio de imágenes.
resource "aws_ecr_repository" "app" {
  name = var.project_name

  # IMMUTABLE: una vez subido "v1.2.3", nadie puede sobrescribirlo con otra
  # imagen. Evita que un atacante reemplace una versión ya aprobada.
  image_tag_mutability = "IMMUTABLE"

  # ECR escanea cada imagen al recibirla (segunda opinión además de Trivy).
  image_scanning_configuration {
    scan_on_push = true
  }

  # Cifrado en reposo con una clave KMS gestionada por nosotros (no la
  # genérica de AWS): permite auditar y revocar el acceso a la clave.
  encryption_configuration {
    encryption_type = "KMS"
    kms_key         = aws_kms_key.ecr.arn
  }
}

# Clave KMS para cifrar el repositorio, con rotación anual automática.
resource "aws_kms_key" "ecr" {
  description             = "Cifrado del repositorio ECR ${var.project_name}"
  enable_key_rotation     = true
  deletion_window_in_days = 7
}

# Proveedor de identidad OIDC de GitHub Actions. AWS confía en los tokens
# firmados por GitHub para esta audiencia.
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

# Política de confianza: QUIÉN puede asumir el rol.
# Solo tokens OIDC de GitHub cuyo "sub" sea exactamente este repositorio y
# esta rama. Un fork o un PR desde otra rama no pueden asumirlo.
data "aws_iam_policy_document" "trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_repository}:ref:refs/heads/${var.github_branch}"]
    }
  }
}

resource "aws_iam_role" "pipeline" {
  name                 = "${var.project_name}-pipeline"
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  max_session_duration = 3600 # 1 hora: lo justo para un pipeline.
}

# Política de permisos: QUÉ puede hacer el rol. Mínimo privilegio.
data "aws_iam_policy_document" "push" {
  # Obtener el token de login de Docker. AWS no permite limitar esta acción
  # a un recurso concreto: exige Resource "*". Es la única excepción a la
  # regla de no usar comodines (ver docs/10-terraform-aws.md).
  statement {
    sid       = "EcrLogin"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  # Subir imágenes, limitado al ARN de NUESTRO repositorio. Sin permisos de
  # borrado ni de cambio de políticas.
  statement {
    sid    = "EcrPushOnlyThisRepo"
    effect = "Allow"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "ecr:PutImage",
    ]
    resources = [aws_ecr_repository.app.arn]
  }
}

resource "aws_iam_role_policy" "push" {
  name   = "ecr-push"
  role   = aws_iam_role.pipeline.id
  policy = data.aws_iam_policy_document.push.json
}