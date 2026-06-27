output "global_cluster_id" {
  value = aws_rds_global_cluster.this.id
}

output "primary_cluster_endpoint" {
  value = aws_rds_cluster.primary.endpoint
}

output "primary_cluster_arn" {
  value = aws_rds_cluster.primary.arn
}

output "secondary_cluster_identifier" {
  description = "Pass this to the failover script as --global-cluster-id's companion target when promoting."
  value       = aws_rds_cluster.secondary.cluster_identifier
}

output "secondary_cluster_reader_endpoint" {
  value = aws_rds_cluster.secondary.reader_endpoint
}

output "db_credentials_secret_arn" {
  value = aws_secretsmanager_secret.db_credentials.arn
}
