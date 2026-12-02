# =============================================================================
# Versiones de Terraform y del provider.
#
# Se acotan para que el resultado sea reproducible: "~> 6.0" acepta 6.x pero
# no 7.0 (que podría romper la sintaxis). Dependabot (ecosistema terraform)
# propone subirlas.
#
# No hay bloque "backend": el estado no se guarda en ningún sitio porque este
# módulo NUNCA se aplica en CI. Solo se valida y se escanea.
# =============================================================================
terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

# El provider se declara sin credenciales. "terraform validate" no contacta a
# AWS, así que no necesita ninguna. Si alguien ejecutara "plan" o "apply",
# AWS pediría credenciales del entorno (nunca escritas en el código).
provider "aws" {
  region = var.aws_region

  # Etiquetas comunes en todos los recursos: permiten saber quién creó qué.
  default_tags {
    tags = {
      Project   = var.project_name
      ManagedBy = "terraform"
    }
  }
}