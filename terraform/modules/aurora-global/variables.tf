variable "name_prefix" {
  type = string
}

variable "primary_subnet_ids" {
  description = "DB subnet IDs in the primary region."
  type        = list(string)
}

variable "secondary_subnet_ids" {
  description = "DB subnet IDs in the DR region."
  type        = list(string)
}

variable "primary_security_group_id" {
  type = string
}

variable "secondary_security_group_id" {
  type = string
}

variable "database_name" {
  type    = string
  default = "appdb"
}

variable "master_username" {
  type    = string
  default = "admin_user"
}

variable "engine_version" {
  type    = string
  default = "8.0.mysql_aurora.3.05.2"
}

variable "instance_class" {
  type    = string
  default = "db.r6g.large"
}

variable "backup_retention_days" {
  type    = number
  default = 7
}

variable "deletion_protection" {
  description = "Should be true for any real production database; default false here only so the example is easy to tear down in testing."
  type        = bool
  default     = false
}

variable "alarm_topic_arn" {
  description = "SNS topic ARN to notify if replication lag exceeds the threshold. If null, no alarm is created."
  type        = string
  default     = null
}

variable "replication_lag_alarm_threshold_ms" {
  description = "Replication lag alarm threshold in milliseconds. Default (60000ms = 60s) is set far inside the 15-minute RPO target deliberately, as an early warning, not a postmortem notification."
  type        = number
  default     = 60000
}
