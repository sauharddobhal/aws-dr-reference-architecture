# S3 Cross-Region Replication with Replication Time Control (RTC). RTC is what makes
# the 15-minute RPO claim defensible rather than aspirational: standard CRR has no
# completion-time SLA, just "typically minutes." RTC's 99.9%-within-15-minutes SLA is
# the specific number this architecture's RPO target is actually built on.
#
# Replication metrics are explicitly enabled on the rule, not left at their default
# (off): without them, there's no CloudWatch data for the DR readiness check
# (scripts/dr_readiness) to query, "replication is configured" and "replication is
# keeping up" are different claims, and only the metrics let you tell them apart.
#
# This module creates resources in TWO regions and needs both provider aliases passed
# in via the `providers` block, the same pattern as the aurora-global module.

resource "aws_s3_bucket" "source" {
  provider = aws.primary
  bucket   = var.source_bucket_name
}

resource "aws_s3_bucket_versioning" "source" {
  provider = aws.primary
  bucket   = aws_s3_bucket.source.id
  versioning_configuration {
    status = "Enabled" # CRR requires versioning on both source and destination
  }
}

resource "aws_s3_bucket" "destination" {
  provider = aws.secondary
  bucket   = var.destination_bucket_name
}

resource "aws_s3_bucket_versioning" "destination" {
  provider = aws.secondary
  bucket   = aws_s3_bucket.destination.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_iam_role" "replication" {
  provider = aws.primary
  name     = "${var.name_prefix}-s3-replication-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "s3.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

data "aws_iam_policy_document" "replication" {
  provider = aws.primary

  statement {
    effect    = "Allow"
    actions   = ["s3:GetReplicationConfiguration", "s3:ListBucket"]
    resources = [aws_s3_bucket.source.arn]
  }
  statement {
    effect    = "Allow"
    actions   = ["s3:GetObjectVersionForReplication", "s3:GetObjectVersionAcl", "s3:GetObjectVersionTagging"]
    resources = ["${aws_s3_bucket.source.arn}/*"]
  }
  statement {
    effect    = "Allow"
    actions   = ["s3:ReplicateObject", "s3:ReplicateDelete", "s3:ReplicateTags"]
    resources = ["${aws_s3_bucket.destination.arn}/*"]
  }
}

resource "aws_iam_role_policy" "replication" {
  provider = aws.primary
  name     = "${var.name_prefix}-s3-replication-policy"
  role     = aws_iam_role.replication.id
  policy   = data.aws_iam_policy_document.replication.json
}

resource "aws_s3_bucket_replication_configuration" "this" {
  provider = aws.primary
  role     = aws_iam_role.replication.arn
  bucket   = aws_s3_bucket.source.id

  depends_on = [aws_s3_bucket_versioning.source, aws_s3_bucket_versioning.destination]

  rule {
    id     = "${var.name_prefix}-crr-rtc"
    status = "Enabled"

    destination {
      bucket        = aws_s3_bucket.destination.arn
      storage_class = var.destination_storage_class

      replication_time {
        status = "Enabled"
        time {
          minutes = 15
        }
      }

      # Required alongside replication_time for RTC; this is what actually emits the
      # CloudWatch metrics (ReplicationLatency, BytesPendingReplication,
      # OperationsPendingReplication) the DR readiness check later queries.
      metrics {
        status = "Enabled"
        event_threshold {
          minutes = 15
        }
      }
    }
  }
}
