# =============================================================================
# Variables de entrada. Todas tienen valor por defecto para que
# "terraform validate" funcione sin un archivo .tfvars.
# =============================================================================

variable "aws_region" {
  description = "Región de AWS donde se crearían los recursos."
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Nombre del proyecto; se usa como nombre del repositorio ECR."
  type        = string
  default     = "secure-api"

  # Validación de entrada: ECR solo acepta minúsculas, números, guiones,
  # guiones bajos, puntos y barras. Fallar aquí es mejor que fallar en AWS.
  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9._/-]{1,254}$", var.project_name))
    error_message = "project_name debe estar en minúsculas y ser un nombre válido de ECR."
  }
}

variable "github_repository" {
  description = "Repositorio de GitHub (owner/nombre) que podrá asumir el rol."
  type        = string
  default     = "miguelgrasso/platform-devsecops-demo"
}

variable "github_branch" {
  description = "Rama desde la que el pipeline puede asumir el rol."
  type        = string
  default     = "main"
}