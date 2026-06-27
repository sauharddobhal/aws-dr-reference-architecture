variable "name_prefix" {
  type = string
}

variable "hosted_zone_id" {
  type = string
}

variable "record_name" {
  description = "DNS record name to manage, e.g. \"app.example.com\"."
  type        = string
}

variable "primary_endpoint" {
  description = "Primary region endpoint (e.g. ALB DNS name) to health-check and route to normally."
  type        = string
}

variable "secondary_endpoint" {
  description = "DR region endpoint to route to when the primary health check fails."
  type        = string
}

variable "health_check_port" {
  type    = number
  default = 443
}

variable "health_check_protocol" {
  type    = string
  default = "HTTPS"
}

variable "health_check_path" {
  type    = string
  default = "/"
}

variable "failure_threshold" {
  description = "Number of consecutive failed checks before the health check is considered unhealthy."
  type        = number
  default     = 3
}

variable "request_interval_seconds" {
  type    = number
  default = 30
}

variable "dns_ttl_seconds" {
  description = "Low TTL so clients pick up a failover quickly; weigh this against the extra DNS query volume a low TTL causes in steady state."
  type        = number
  default     = 60
}

variable "alarm_topic_arn" {
  description = "SNS topic ARN to notify when the health check fails. If null, no alarm is created."
  type        = string
  default     = null
}
