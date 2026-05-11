# Terraform Variables - Production Environment

variable "domain_name" {
  description = "Domain name for the application"
  type        = string
  default     = "banking.example.com"
}

variable "enable_monitoring" {
  description = "Enable monitoring stack deployment"
  type        = bool
  default     = true
}

variable "enable_logging" {
  description = "Enable ELK stack for logging"
  type        = bool
  default     = true
}
