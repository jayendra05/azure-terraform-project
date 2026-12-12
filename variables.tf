variable "environment" {
  description = "Environment folder to load: dev, staging, or prod."
  type        = string
  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be dev, staging, or prod."
  }
}

variable "subscription_id" {
  description = "Azure subscription ID. Supply through TF_VAR_subscription_id or CI variables."
  type        = string
  sensitive   = true
}

variable "tenant_id" {
  description = "Microsoft Entra tenant ID. Used by the AzureRM provider through ARM_TENANT_ID."
  type        = string
  sensitive   = true
}

variable "vm_admin_password" {
  description = "Local administrator password for Windows VMs. Never put this in JSON or Git."
  type        = string
  sensitive   = true
}
