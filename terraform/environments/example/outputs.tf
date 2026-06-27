output "global_cluster_id" {
  value = module.aurora_global.global_cluster_id
}

output "secondary_cluster_identifier" {
  description = "Pass this to failover.py --secondary-cluster-id when promoting."
  value       = module.aurora_global.secondary_cluster_identifier
}

output "dns_record_fqdn" {
  value = module.failover_dns.record_fqdn
}

output "primary_backup_vault" {
  value = module.cross_region_backup.primary_vault_name
}
