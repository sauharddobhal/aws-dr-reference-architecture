# AWS Backup with a cross-region copy rule. This is the governance/compliance layer,
# not the primary RPO mechanism, see the README's RPO table for why that distinction
# matters: backups are bounded by schedule frequency, Aurora Global Database and S3
# RTC are what actually deliver the 15-minute RPO target.

resource "aws_backup_vault" "primary" {
  provider = aws.primary
  name     = "${var.name_prefix}-backup-vault-primary"
}

resource "aws_backup_vault" "secondary" {
  provider = aws.secondary
  name     = "${var.name_prefix}-backup-vault-secondary"
}

resource "aws_backup_vault_lock_configuration" "primary" {
  count               = var.enable_vault_lock ? 1 : 0
  provider            = aws.primary
  backup_vault_name   = aws_backup_vault.primary.name
  min_retention_days  = var.vault_lock_min_retention_days
  max_retention_days  = var.vault_lock_max_retention_days
}

resource "aws_iam_role" "backup" {
  provider = aws.primary
  name     = "${var.name_prefix}-backup-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "backup.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "backup" {
  provider   = aws.primary
  role       = aws_iam_role.backup.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup"
}

resource "aws_iam_role_policy_attachment" "restore" {
  provider   = aws.primary
  role       = aws_iam_role.backup.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForRestores"
}

resource "aws_backup_plan" "this" {
  provider = aws.primary
  name     = "${var.name_prefix}-backup-plan"

  rule {
    rule_name         = "${var.name_prefix}-scheduled-backup"
    target_vault_name = aws_backup_vault.primary.name
    schedule          = var.backup_schedule_cron

    lifecycle {
      delete_after = var.backup_retention_days
    }

    copy_action {
      destination_vault_arn = aws_backup_vault.secondary.arn

      lifecycle {
        delete_after = var.backup_retention_days
      }
    }
  }
}

resource "aws_backup_selection" "this" {
  provider     = aws.primary
  name         = "${var.name_prefix}-backup-selection"
  iam_role_arn = aws_iam_role.backup.arn
  plan_id      = aws_backup_plan.this.id

  resources = var.backup_resource_arns
}
