variable "name_prefix" {
  type = string
}

variable "backup_resource_arns" {
  description = "ARNs of resources to back up, e.g. the Aurora cluster ARN."
  type        = list(string)
}

variable "backup_schedule_cron" {
  description = "AWS Backup cron schedule expression."
  type        = string
  default     = "cron(0 3 * * ? *)" # daily at 3 AM UTC
}

variable "backup_retention_days" {
  type    = number
  default = 35
}

variable "enable_vault_lock" {
  description = "Vault Lock prevents deletion or shortening of retention, even by the account root user, until the lock matures. Recommended true for any real compliance posture; default false here only so the example is easy to tear down in testing, Vault Lock in compliance mode cannot be undone once matured."
  type        = bool
  default     = false
}

variable "vault_lock_min_retention_days" {
  type    = number
  default = 7
}

variable "vault_lock_max_retention_days" {
  type    = number
  default = 365
}
