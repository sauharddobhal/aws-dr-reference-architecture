variable "name_prefix" {
  type = string
}

variable "source_bucket_name" {
  description = "Globally-unique bucket name in the primary region."
  type        = string
}

variable "destination_bucket_name" {
  description = "Globally-unique bucket name in the DR region."
  type        = string
}

variable "destination_storage_class" {
  type    = string
  default = "STANDARD"
}
