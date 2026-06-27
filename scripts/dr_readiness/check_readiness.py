"""DR readiness check: answers "if we failed over right now, what would our actual RPO
be," using real CloudWatch metrics, not the planning-time numbers in the README.

This exists because "RPO under 15 minutes" is a target the architecture is designed to
meet, not a guarantee that holds regardless of what's actually happening in your
account right now. A misconfigured replication rule, a sustained write spike outpacing
replication, or a secondary cluster that's quietly fallen behind would all violate the
target while every Terraform resource still shows as healthy. This script is the
difference between "DR is configured" and "DR is currently working."

Database lag and S3 replication lag are the two metrics that make up the actual RPO
estimate. Time since the last successful backup is reported separately and explicitly
excluded from the RPO estimate, consistent with the README's own point: backups are a
governance/compliance layer, not the primary RPO mechanism, folding backup age into the
RPO number would contradict that distinction.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta, timezone


@dataclass
class ReadinessReport:
    database_replication_lag_ms: float | None
    s3_replication_latency_seconds: float | None
    s3_bytes_pending: float | None
    last_successful_backup_age_hours: float | None
    rpo_target_seconds: float
    estimated_current_rpo_seconds: float | None
    within_target: bool | None


def _latest_datapoint(cloudwatch_client, namespace: str, metric_name: str, dimensions: list[dict], statistic: str = "Maximum", lookback_minutes: int = 30) -> float | None:
    end_time = datetime.now(timezone.utc)
    start_time = end_time - timedelta(minutes=lookback_minutes)

    response = cloudwatch_client.get_metric_statistics(
        Namespace=namespace,
        MetricName=metric_name,
        Dimensions=dimensions,
        StartTime=start_time,
        EndTime=end_time,
        Period=300,
        Statistics=[statistic],
    )
    datapoints = response.get("Datapoints", [])
    if not datapoints:
        return None
    latest = max(datapoints, key=lambda d: d["Timestamp"])
    return latest[statistic]


def get_database_replication_lag_ms(cloudwatch_client, secondary_cluster_id: str) -> float | None:
    return _latest_datapoint(
        cloudwatch_client,
        namespace="AWS/RDS",
        metric_name="AuroraGlobalDBReplicationLag",
        dimensions=[{"Name": "DBClusterIdentifier", "Value": secondary_cluster_id}],
    )


def get_s3_replication_metrics(
    cloudwatch_client, source_bucket: str, destination_bucket: str, rule_id: str
) -> tuple[float | None, float | None]:
    dimensions = [
        {"Name": "SourceBucket", "Value": source_bucket},
        {"Name": "DestinationBucket", "Value": destination_bucket},
        {"Name": "RuleId", "Value": rule_id},
    ]
    latency = _latest_datapoint(cloudwatch_client, "AWS/S3", "ReplicationLatency", dimensions)
    pending_bytes = _latest_datapoint(cloudwatch_client, "AWS/S3", "BytesPendingReplication", dimensions)
    return latency, pending_bytes


def get_last_successful_backup_age_hours(backup_client, backup_vault_name: str, now: datetime | None = None) -> float | None:
    now = now or datetime.now(timezone.utc)
    response = backup_client.list_recovery_points_by_backup_vault(BackupVaultName=backup_vault_name)
    completed = [
        rp for rp in response.get("RecoveryPoints", [])
        if rp.get("Status") == "COMPLETED" and rp.get("CreationDate")
    ]
    if not completed:
        return None
    most_recent = max(completed, key=lambda rp: rp["CreationDate"])
    age = now - most_recent["CreationDate"]
    return age.total_seconds() / 3600


def build_readiness_report(
    database_replication_lag_ms: float | None,
    s3_replication_latency_seconds: float | None,
    s3_bytes_pending: float | None,
    last_successful_backup_age_hours: float | None,
    rpo_target_seconds: float = 900,  # 15 minutes
) -> ReadinessReport:
    candidates = []
    if database_replication_lag_ms is not None:
        candidates.append(database_replication_lag_ms / 1000)
    if s3_replication_latency_seconds is not None:
        candidates.append(s3_replication_latency_seconds)

    estimated_rpo = max(candidates) if candidates else None
    within_target = estimated_rpo <= rpo_target_seconds if estimated_rpo is not None else None

    return ReadinessReport(
        database_replication_lag_ms=database_replication_lag_ms,
        s3_replication_latency_seconds=s3_replication_latency_seconds,
        s3_bytes_pending=s3_bytes_pending,
        last_successful_backup_age_hours=last_successful_backup_age_hours,
        rpo_target_seconds=rpo_target_seconds,
        estimated_current_rpo_seconds=estimated_rpo,
        within_target=within_target,
    )


def format_readiness_report(report: ReadinessReport) -> str:
    lines = ["DR readiness report", ""]

    if report.database_replication_lag_ms is not None:
        lines.append(f"Database replication lag: {report.database_replication_lag_ms:.0f} ms")
    else:
        lines.append("Database replication lag: NO DATA (check the secondary cluster ID and that metrics are flowing)")

    if report.s3_replication_latency_seconds is not None:
        lines.append(f"S3 replication latency: {report.s3_replication_latency_seconds:.0f} seconds")
    else:
        lines.append("S3 replication latency: NO DATA (metrics take up to 15 minutes to appear after enabling RTC)")

    if report.s3_bytes_pending is not None:
        lines.append(f"S3 bytes pending replication: {report.s3_bytes_pending:,.0f}")

    if report.last_successful_backup_age_hours is not None:
        lines.append(
            f"Last successful backup: {report.last_successful_backup_age_hours:.1f} hours ago "
            f"(governance layer, not part of the RPO estimate below, see module docstring)"
        )
    else:
        lines.append("Last successful backup: NO COMPLETED RECOVERY POINTS FOUND")

    lines.append("")
    if report.estimated_current_rpo_seconds is not None:
        status = "WITHIN TARGET" if report.within_target else "EXCEEDS TARGET"
        lines.append(
            f"Estimated current RPO: {report.estimated_current_rpo_seconds:.0f}s "
            f"(target: {report.rpo_target_seconds:.0f}s) -> {status}"
        )
    else:
        lines.append("Estimated current RPO: UNKNOWN, no replication metrics returned data")

    return "\n".join(lines)


def main() -> int:
    import argparse
    import sys

    import boto3

    parser = argparse.ArgumentParser(description="Check the actual current DR RPO posture.")
    parser.add_argument("--secondary-cluster-id", required=True)
    parser.add_argument("--source-bucket", required=True)
    parser.add_argument("--destination-bucket", required=True)
    parser.add_argument("--s3-rule-id", required=True)
    parser.add_argument("--backup-vault-name", required=True)
    parser.add_argument("--rpo-target-seconds", type=float, default=900)
    args = parser.parse_args()

    cloudwatch_client = boto3.client("cloudwatch")
    backup_client = boto3.client("backup")

    db_lag = get_database_replication_lag_ms(cloudwatch_client, args.secondary_cluster_id)
    s3_latency, s3_pending = get_s3_replication_metrics(
        cloudwatch_client, args.source_bucket, args.destination_bucket, args.s3_rule_id
    )
    backup_age = get_last_successful_backup_age_hours(backup_client, args.backup_vault_name)

    report = build_readiness_report(db_lag, s3_latency, s3_pending, backup_age, args.rpo_target_seconds)
    print(format_readiness_report(report))

    return 0 if report.within_target in (True, None) else 1


if __name__ == "__main__":
    import sys
    sys.exit(main())
