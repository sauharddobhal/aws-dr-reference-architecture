import sys
from pathlib import Path
from unittest.mock import MagicMock

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "failover"))

from failover import (  # noqa: E402
    PromotionTimeoutError,
    promote,
    verify_promotion,
    wait_for_promotion,
)


def test_promote_dry_run_does_not_call_aws():
    rds_client = MagicMock()
    result = promote(rds_client, "global-1", "arn:aws:rds:us-west-2:123:cluster:secondary", planned=False, dry_run=True)
    assert result.would_execute is False
    rds_client.failover_global_cluster.assert_not_called()
    rds_client.switchover_global_cluster.assert_not_called()


def test_promote_unplanned_calls_failover_with_allow_data_loss():
    rds_client = MagicMock()
    promote(rds_client, "global-1", "arn:secondary", planned=False, dry_run=False)
    rds_client.failover_global_cluster.assert_called_once_with(
        GlobalClusterIdentifier="global-1",
        TargetDbClusterIdentifier="arn:secondary",
        AllowDataLoss=True,
    )
    rds_client.switchover_global_cluster.assert_not_called()


def test_promote_planned_calls_switchover_not_failover():
    rds_client = MagicMock()
    promote(rds_client, "global-1", "arn:secondary", planned=True, dry_run=False)
    rds_client.switchover_global_cluster.assert_called_once_with(
        GlobalClusterIdentifier="global-1",
        TargetDbClusterIdentifier="arn:secondary",
    )
    rds_client.failover_global_cluster.assert_not_called()


def test_wait_for_promotion_returns_once_failover_state_clears():
    rds_client = MagicMock()
    rds_client.describe_global_clusters.side_effect = [
        {"GlobalClusters": [{"FailoverState": {"Status": "failing-over"}}]},
        {"GlobalClusters": [{"FailoverState": {"Status": "failing-over"}}]},
        {"GlobalClusters": [{}]},  # no FailoverState key once complete
    ]
    sleeps = []
    cluster = wait_for_promotion(
        rds_client, "global-1", timeout_seconds=100,
        sleep_fn=lambda s: sleeps.append(s),
        now_fn=iter([0, 1, 2, 3]).__next__,
    )
    assert cluster == {}
    assert len(sleeps) == 2  # slept twice before the third call succeeded


def test_wait_for_promotion_raises_on_timeout():
    rds_client = MagicMock()
    rds_client.describe_global_clusters.return_value = {
        "GlobalClusters": [{"FailoverState": {"Status": "failing-over"}}]
    }
    times = iter([0, 50, 150])  # third call exceeds the 100s deadline
    with pytest.raises(PromotionTimeoutError):
        wait_for_promotion(
            rds_client, "global-1", timeout_seconds=100,
            sleep_fn=lambda s: None,
            now_fn=lambda: next(times),
        )


def test_verify_promotion_true_when_available_and_not_a_read_replica():
    rds_client = MagicMock()
    rds_client.describe_db_clusters.return_value = {
        "DBClusters": [{"Status": "available", "ReadReplicaIdentifiers": []}]
    }
    assert verify_promotion(rds_client, "secondary-cluster") is True


def test_verify_promotion_false_when_not_available():
    rds_client = MagicMock()
    rds_client.describe_db_clusters.return_value = {
        "DBClusters": [{"Status": "modifying", "ReadReplicaIdentifiers": []}]
    }
    assert verify_promotion(rds_client, "secondary-cluster") is False
