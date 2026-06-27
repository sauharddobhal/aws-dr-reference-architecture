# Aurora Global Database: one primary cluster in the primary region, one secondary
# cluster (read-only until promoted) in the DR region, linked via a global cluster.
#
# This module creates resources in TWO regions and therefore needs two aws provider
# configurations passed in via the `providers` block when called: one aliased to the
# primary region, one to the DR region. See environments/example/main.tf for how
# that's wired.

resource "random_password" "master" {
  length  = 24
  special = false
}

resource "aws_secretsmanager_secret" "db_credentials" {
  provider = aws.primary
  name     = "${var.name_prefix}-db-credentials"
}

resource "aws_secretsmanager_secret_version" "db_credentials" {
  provider  = aws.primary
  secret_id = aws_secretsmanager_secret.db_credentials.id
  secret_string = jsonencode({
    username = var.master_username
    password = random_password.master.result
  })
}

resource "aws_rds_global_cluster" "this" {
  provider                  = aws.primary
  global_cluster_identifier = "${var.name_prefix}-global"
  engine                    = "aurora-mysql"
  engine_version            = var.engine_version
  database_name             = var.database_name
  storage_encrypted         = true
}

# --- Primary region cluster ---

resource "aws_db_subnet_group" "primary" {
  provider   = aws.primary
  name       = "${var.name_prefix}-primary-subnet-group"
  subnet_ids = var.primary_subnet_ids
}

resource "aws_rds_cluster" "primary" {
  provider                  = aws.primary
  cluster_identifier        = "${var.name_prefix}-primary"
  engine                    = aws_rds_global_cluster.this.engine
  engine_version            = aws_rds_global_cluster.this.engine_version
  global_cluster_identifier = aws_rds_global_cluster.this.id
  master_username            = var.master_username
  master_password            = random_password.master.result
  db_subnet_group_name       = aws_db_subnet_group.primary.name
  vpc_security_group_ids     = [var.primary_security_group_id]
  storage_encrypted          = true
  backup_retention_period    = var.backup_retention_days
  skip_final_snapshot        = !var.deletion_protection
  deletion_protection        = var.deletion_protection
}

resource "aws_rds_cluster_instance" "primary" {
  provider           = aws.primary
  identifier         = "${var.name_prefix}-primary-instance"
  cluster_identifier = aws_rds_cluster.primary.id
  engine             = aws_rds_cluster.primary.engine
  engine_version     = aws_rds_cluster.primary.engine_version
  instance_class     = var.instance_class
}

# --- DR region secondary cluster ---
# No master_username/master_password here: a Global Database secondary cluster
# inherits the primary's credentials and storage, it is not a separately
# authenticated cluster until it's promoted (which is exactly what the failover
# script does).

resource "aws_db_subnet_group" "secondary" {
  provider   = aws.secondary
  name       = "${var.name_prefix}-secondary-subnet-group"
  subnet_ids = var.secondary_subnet_ids
}

resource "aws_rds_cluster" "secondary" {
  provider                  = aws.secondary
  cluster_identifier        = "${var.name_prefix}-secondary"
  engine                    = aws_rds_global_cluster.this.engine
  engine_version            = aws_rds_global_cluster.this.engine_version
  global_cluster_identifier = aws_rds_global_cluster.this.id
  db_subnet_group_name      = aws_db_subnet_group.secondary.name
  vpc_security_group_ids    = [var.secondary_security_group_id]
  storage_encrypted         = true
  skip_final_snapshot       = !var.deletion_protection
  deletion_protection       = var.deletion_protection

  depends_on = [aws_rds_cluster_instance.primary]
}

resource "aws_rds_cluster_instance" "secondary" {
  provider           = aws.secondary
  identifier         = "${var.name_prefix}-secondary-instance"
  cluster_identifier = aws_rds_cluster.secondary.id
  engine             = aws_rds_cluster.secondary.engine
  engine_version     = aws_rds_cluster.secondary.engine_version
  instance_class     = var.instance_class
}

# --- Replication lag monitoring ---
# AuroraGlobalDBReplicationLag is reported on the secondary cluster, in milliseconds.
# The alarm threshold here is set far inside the 15-minute RPO target deliberately
# (60 seconds, not 15 minutes): an alarm that only fires once you've already blown the
# RPO target is a postmortem notification, not an early warning. This is meant to catch
# replication degrading long before it becomes an actual RPO problem.

resource "aws_cloudwatch_metric_alarm" "replication_lag" {
  count               = var.alarm_topic_arn != null ? 1 : 0
  provider            = aws.secondary
  alarm_name          = "${var.name_prefix}-aurora-replication-lag"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 3
  metric_name         = "AuroraGlobalDBReplicationLag"
  namespace           = "AWS/RDS"
  period              = 60
  statistic           = "Maximum"
  threshold           = var.replication_lag_alarm_threshold_ms
  treat_missing_data  = "missing" # missing data on this metric often means the secondary isn't reporting at all, worth treating as a signal, not silence

  dimensions = {
    DBClusterIdentifier = aws_rds_cluster.secondary.cluster_identifier
  }

  alarm_actions = [var.alarm_topic_arn]
  ok_actions    = [var.alarm_topic_arn]
}
