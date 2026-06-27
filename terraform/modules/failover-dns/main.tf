# Route 53 health check on the primary endpoint, with failover routing policy records
# pointing at primary normally and DR when the health check fails. This is the
# detection-and-cutover layer; the actual database promotion is handled by the
# failover script in scripts/failover/, not by Route 53 itself, Route 53 only changes
# where DNS points, it has no idea whether the DR region's database is actually
# writable yet.

resource "aws_route53_health_check" "primary" {
  fqdn              = var.primary_endpoint
  port              = var.health_check_port
  type              = var.health_check_protocol
  resource_path     = var.health_check_path
  failure_threshold = var.failure_threshold
  request_interval  = var.request_interval_seconds

  tags = {
    Name = "${var.name_prefix}-primary-health-check"
  }
}

resource "aws_route53_record" "primary" {
  zone_id = var.hosted_zone_id
  name    = var.record_name
  type    = "CNAME"
  ttl     = var.dns_ttl_seconds

  set_identifier  = "primary"
  failover_routing_policy {
    type = "PRIMARY"
  }
  health_check_id = aws_route53_health_check.primary.id
  records         = [var.primary_endpoint]
}

resource "aws_route53_record" "secondary" {
  zone_id = var.hosted_zone_id
  name    = var.record_name
  type    = "CNAME"
  ttl     = var.dns_ttl_seconds

  set_identifier = "secondary"
  failover_routing_policy {
    type = "SECONDARY"
  }
  records = [var.secondary_endpoint]
}

resource "aws_cloudwatch_metric_alarm" "health_check_failed" {
  count               = var.alarm_topic_arn != null ? 1 : 0
  alarm_name          = "${var.name_prefix}-primary-health-check-failed"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 1
  metric_name         = "HealthCheckStatus"
  namespace           = "AWS/Route53"
  period              = 60
  statistic           = "Minimum"
  threshold           = 1
  treat_missing_data  = "breaching" # missing health check data is itself a signal something's wrong, not a reason to stay quiet

  dimensions = {
    HealthCheckId = aws_route53_health_check.primary.id
  }

  # Route 53 health check metrics are only available in us-east-1, this alarm must be
  # created with a provider aliased there regardless of which region the rest of the
  # stack runs in, the same us-east-1 constraint as CloudFront's WAF in the
  # wordpress-high-traffic-aws repo, a recurring AWS quirk, not a one-off.
  provider = aws.us_east_1

  alarm_actions = [var.alarm_topic_arn]
  ok_actions    = [var.alarm_topic_arn]
}
