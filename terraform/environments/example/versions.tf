terraform {
  required_version = ">= 1.5"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.5"
    }
  }

  # Configure your own backend; see backend.tf.example for a starting point.
}

provider "aws" {
  region = var.primary_region
}

provider "aws" {
  alias  = "primary"
  region = var.primary_region
}

provider "aws" {
  alias  = "secondary"
  region = var.secondary_region
}

# Required by the failover-dns module's CloudWatch alarm on the Route 53 health check:
# that metric is only ever published in us-east-1 regardless of var.primary_region.
provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"
}
