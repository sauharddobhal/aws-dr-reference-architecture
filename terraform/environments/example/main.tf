# Wires aurora-global, s3-replication, cross-region-backup, and failover-dns together
# into one deployable DR architecture spanning two regions, plus us-east-1 for the two
# AWS quirks that specifically require it (CloudFront/WAF in other repos in this
# portfolio, Route 53 health check alarms here).

resource "aws_security_group" "primary_db" {
  provider = aws.primary
  name     = "${var.name_prefix}-primary-db-sg"
  vpc_id   = var.primary_vpc_id

  ingress {
    from_port   = 3306
    to_port     = 3306
    protocol    = "tcp"
    cidr_blocks = [var.primary_vpc_cidr]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_security_group" "secondary_db" {
  provider = aws.secondary
  name     = "${var.name_prefix}-secondary-db-sg"
  vpc_id   = var.secondary_vpc_id

  ingress {
    from_port   = 3306
    to_port     = 3306
    protocol    = "tcp"
    cidr_blocks = [var.secondary_vpc_cidr]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_sns_topic" "alerts" {
  provider = aws.primary
  name     = "${var.name_prefix}-dr-alerts"
}

resource "aws_sns_topic_subscription" "alerts_email" {
  count     = var.alert_email != null ? 1 : 0
  provider  = aws.primary
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# A separate topic in us-east-1, since the Route 53 health check alarm must live there
# and an alarm's actions must be in the same region as the alarm itself.
resource "aws_sns_topic" "alerts_us_east_1" {
  count    = var.alert_email != null ? 1 : 0
  provider = aws.us_east_1
  name     = "${var.name_prefix}-dr-alerts-us-east-1"
}

resource "aws_sns_topic_subscription" "alerts_us_east_1_email" {
  count     = var.alert_email != null ? 1 : 0
  provider  = aws.us_east_1
  topic_arn = aws_sns_topic.alerts_us_east_1[0].arn
  protocol  = "email"
  endpoint  = var.alert_email
}

module "aurora_global" {
  source = "../../modules/aurora-global"
  providers = {
    aws.primary   = aws.primary
    aws.secondary = aws.secondary
  }

  name_prefix                  = var.name_prefix
  primary_subnet_ids           = var.primary_db_subnet_ids
  secondary_subnet_ids         = var.secondary_db_subnet_ids
  primary_security_group_id    = aws_security_group.primary_db.id
  secondary_security_group_id  = aws_security_group.secondary_db.id
  deletion_protection          = var.deletion_protection
  alarm_topic_arn              = var.alert_email != null ? aws_sns_topic.alerts.arn : null
}

module "s3_replication" {
  source = "../../modules/s3-replication"
  providers = {
    aws.primary   = aws.primary
    aws.secondary = aws.secondary
  }

  name_prefix              = var.name_prefix
  source_bucket_name       = var.source_bucket_name
  destination_bucket_name  = var.destination_bucket_name
}

module "cross_region_backup" {
  source = "../../modules/cross-region-backup"
  providers = {
    aws.primary   = aws.primary
    aws.secondary = aws.secondary
  }

  name_prefix          = var.name_prefix
  backup_resource_arns = [module.aurora_global.primary_cluster_arn]
  enable_vault_lock    = var.enable_vault_lock
}

module "failover_dns" {
  source = "../../modules/failover-dns"
  providers = {
    aws.us_east_1 = aws.us_east_1
  }

  name_prefix         = var.name_prefix
  hosted_zone_id      = var.hosted_zone_id
  record_name         = var.dns_record_name
  primary_endpoint    = var.primary_app_endpoint
  secondary_endpoint  = var.secondary_app_endpoint
  alarm_topic_arn     = var.alert_email != null ? aws_sns_topic.alerts_us_east_1[0].arn : null
}
