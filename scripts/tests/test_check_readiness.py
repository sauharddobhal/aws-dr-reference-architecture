import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest.mock import MagicMock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "dr_readiness"))

from check_readiness import (  # noqa: E402
    build_readiness_report,
    format_readiness_report,
    get_database_replication_lag_ms,
    get_last_successful_backup_age_hours,
    get_s3_replication_metrics,
)


def test_get_database_replication_lag_returns_latest_datapoint():
    cw_client = MagicMock()
    now = datetime.now(timezone.utc)
    cw_client.get_metric_statistics.return_value = {
        "Datapoints": [
            {"Timestamp": now - timedelta(minutes=10), "Maximum": 500.0},
            {"Timestamp": now - timedelta(minutes=1), "Maximum": 120.0},  # most recent
        ]
    }
    lag = get_database_replication_lag_ms(cw_client, "secondary-cluster")
    assert lag == 120.0


def test_get_database_replication_lag_returns_none_with_no_data():
    cw_client = MagicMock()
    cw_client.get_metric_statistics.return_value = {"Datapoints": []}
    assert get_database_replication_lag_ms(cw_client, "secondary-cluster") is None


def test_get_s3_replication_metrics_queries_correct_dimensions():
    cw_client = MagicMock()
    cw_client.get_metric_statistics.return_value = {"Datapoints": []}
    get_s3_replication_metrics(cw_client, "src-bucket", "dst-bucket", "rule-1")

    calls = cw_client.get_metric_statistics.call_args_list
    metric_names = {c.kwargs["MetricName"] for c in calls}
    assert metric_names == {"ReplicationLatency", "BytesPendingReplication"}
    for call in calls:
        dims = {d["Name"]: d["Value"] for d in call.kwargs["Dimensions"]}
        assert dims == {"SourceBucket": "src-bucket", "DestinationBucket": "dst-bucket", "RuleId": "rule-1"}


def test_get_last_successful_backup_age_only_counts_completed_recovery_points():
    backup_client = MagicMock()
    now = datetime.now(timezone.utc)
    backup_client.list_recovery_points_by_backup_vault.return_value = {
        "RecoveryPoints": [
            {"Status": "COMPLETED", "CreationDate": now - timedelta(hours=5)},
            {"Status": "FAILED", "CreationDate": now - timedelta(hours=1)},  # should be ignored
            {"Status": "COMPLETED", "CreationDate": now - timedelta(hours=2)},  # most recent completed
        ]
    }
    age = get_last_successful_backup_age_hours(backup_client, "vault-1", now=now)
    assert age == 2.0


def test_get_last_successful_backup_age_none_when_nothing_completed():
    backup_client = MagicMock()
    backup_client.list_recovery_points_by_backup_vault.return_value = {
        "RecoveryPoints": [{"Status": "FAILED", "CreationDate": datetime.now(timezone.utc)}]
    }
    assert get_last_successful_backup_age_hours(backup_client, "vault-1") is None


def test_build_readiness_report_takes_the_max_of_db_and_s3_lag():
    report = build_readiness_report(
        database_replication_lag_ms=200,   # 0.2s
        s3_replication_latency_seconds=600,  # 600s, the larger of the two
        s3_bytes_pending=1000,
        last_successful_backup_age_hours=4,
    )
    assert report.estimated_current_rpo_seconds == 600


def test_build_readiness_report_within_target_when_under_rpo():
    report = build_readiness_report(
        database_replication_lag_ms=500, s3_replication_latency_seconds=300,
        s3_bytes_pending=0, last_successful_backup_age_hours=1,
        rpo_target_seconds=900,
    )
    assert report.within_target is True


def test_build_readiness_report_exceeds_target_when_over_rpo():
    report = build_readiness_report(
        database_replication_lag_ms=500, s3_replication_latency_seconds=1200,  # exceeds 900s target
        s3_bytes_pending=0, last_successful_backup_age_hours=1,
        rpo_target_seconds=900,
    )
    assert report.within_target is False


def test_build_readiness_report_backup_age_never_affects_rpo_estimate():
    # Core honesty constraint from the module docstring: backup age is reported, not
    # folded into the RPO number, regardless of how stale the backup is. db_lag=500ms
    # (0.5s) and s3_latency=300s -> max is 300s; backup_age=999h must not change that.
    report = build_readiness_report(
        database_replication_lag_ms=500, s3_replication_latency_seconds=300,
        s3_bytes_pending=0, last_successful_backup_age_hours=999,  # very stale backup
    )
    assert report.estimated_current_rpo_seconds == 300


def test_build_readiness_report_unknown_when_no_metrics_at_all():
    report = build_readiness_report(None, None, None, None)
    assert report.estimated_current_rpo_seconds is None
    assert report.within_target is None


def test_format_readiness_report_labels_backup_as_governance_not_rpo():
    report = build_readiness_report(500, 300, 0, 4)
    text = format_readiness_report(report)
    assert "governance layer" in text


def test_format_readiness_report_handles_missing_data_gracefully():
    report = build_readiness_report(None, None, None, None)
    text = format_readiness_report(report)
    assert "NO DATA" in text
    assert "UNKNOWN" in text
