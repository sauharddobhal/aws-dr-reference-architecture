output "primary_vault_name" {
  value = aws_backup_vault.primary.name
}

output "secondary_vault_name" {
  value = aws_backup_vault.secondary.name
}

output "backup_plan_id" {
  value = aws_backup_plan.this.id
}
