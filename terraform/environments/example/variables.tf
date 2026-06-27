variable "name_prefix" {
  type    = string
  default = "dr-example"
}

variable "primary_region" {
  type    = string
  default = "us-east-1"
}

variable "secondary_region" {
  type    = string
  default = "us-west-2"
}

variable "primary_vpc_id" {
  type = string
}

variable "secondary_vpc_id" {
  type = string
}

variable "primary_vpc_cidr" {
  type = string
}

variable "secondary_vpc_cidr" {
  type = string
}

variable "primary_db_subnet_ids" {
  type = list(string)
}

variable "secondary_db_subnet_ids" {
  type = list(string)
}

variable "deletion_protection" {
  description = "Should be true for any real production deployment; default false here only so the example is easy to tear down in testing."
  type        = bool
  default     = false
}

variable "source_bucket_name" {
  description = "Globally-unique S3 bucket name in the primary region."
  type        = string
}

variable "destination_bucket_name" {
  description = "Globally-unique S3 bucket name in the DR region."
  type        = string
}

variable "enable_vault_lock" {
  type    = bool
  default = false
}

variable "hosted_zone_id" {
  type = string
}

variable "dns_record_name" {
  type = string
}

variable "primary_app_endpoint" {
  description = "Primary region application endpoint (e.g. an ALB DNS name) to health-check."
  type        = string
}

variable "secondary_app_endpoint" {
  description = "DR region application endpoint to fail over to."
  type        = string
}

variable "alert_email" {
  description = "Optional email for DR alerts (replication lag, health check failures). If null, no alarms are created."
  type        = string
  default     = null
}
