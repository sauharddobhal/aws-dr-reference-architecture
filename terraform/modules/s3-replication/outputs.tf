output "source_bucket_name" {
  value = aws_s3_bucket.source.id
}

output "destination_bucket_name" {
  value = aws_s3_bucket.destination.id
}

output "replication_role_arn" {
  value = aws_iam_role.replication.arn
}
