"""DR failover orchestration: promotes the Aurora Global Database secondary cluster to
primary. Defaults to dry-run; --execute is required to actually call a state-changing
AWS API.

Two distinct operations, not one, because AWS distinguishes them for a real reason:
    --planned   uses switchover_global_cluster: no data loss, used for drills and
                regional rotation, AWS's own recommended API for this case
    (default)   uses failover_global_cluster with AllowDataLoss=True: the real
                disaster scenario, where waiting for full sync before promoting isn't
                an option

DNS cutover is NOT a step in this script. The failover-dns Terraform module's Route 53
failover routing policy switches automatically based on the health check, once the
secondary database is promoted and the application in the DR region is healthy, DNS
follows on its own. A separate manual "update DNS" step here would be redundant with
what the infrastructure already does, and worse, it would invite someone to skip the
actual health check semantics and just force traffic over before the database is
really ready.
"""

from __future__ import annotations

import argparse
import sys
import time
from dataclasses import dataclass


class PromotionTimeoutError(Exception):
    pass


@dataclass
class PromotionResult:
    would_execute: bool
    operation: str  # "switchover" | "failover"
    global_cluster_id: str
    secondary_cluster_arn: str


def promote(
    rds_client,
    global_cluster_id: str,
    secondary_cluster_arn: str,
    planned: bool,
    dry_run: bool,
) -> PromotionResult:
    operation = "switchover" if planned else "failover"

    if dry_run:
        print(
            f"[DRY RUN] Would {operation} global cluster '{global_cluster_id}', "
            f"promoting '{secondary_cluster_arn}' to primary."
        )
        return PromotionResult(False, operation, global_cluster_id, secondary_cluster_arn)

    print(f"Executing {operation} on global cluster '{global_cluster_id}'...")
    if planned:
        rds_client.switchover_global_cluster(
            GlobalClusterIdentifier=global_cluster_id,
            TargetDbClusterIdentifier=secondary_cluster_arn,
        )
    else:
        rds_client.failover_global_cluster(
            GlobalClusterIdentifier=global_cluster_id,
            TargetDbClusterIdentifier=secondary_cluster_arn,
            AllowDataLoss=True,
        )
    return PromotionResult(True, operation, global_cluster_id, secondary_cluster_arn)


def wait_for_promotion(
    rds_client,
    global_cluster_id: str,
    timeout_seconds: int = 600,
    poll_interval_seconds: int = 10,
    sleep_fn=time.sleep,
    now_fn=time.monotonic,
) -> dict:
    """Polls describe_global_clusters until the FailoverState clears (promotion
    complete) or the timeout is reached. Returns the final global cluster description.
    """
    deadline = now_fn() + timeout_seconds

    while True:
        response = rds_client.describe_global_clusters(GlobalClusterIdentifier=global_cluster_id)
        cluster = response["GlobalClusters"][0]
        failover_state = cluster.get("FailoverState")

        if not failover_state:
            return cluster

        if now_fn() >= deadline:
            raise PromotionTimeoutError(
                f"Promotion did not complete within {timeout_seconds}s; "
                f"last known status: {failover_state.get('Status')}"
            )

        sleep_fn(poll_interval_seconds)


def verify_promotion(rds_client, promoted_cluster_id: str) -> bool:
    """Confirms the promoted cluster is now a writer, not just that the API call
    returned without error.
    """
    response = rds_client.describe_db_clusters(DBClusterIdentifier=promoted_cluster_id)
    cluster = response["DBClusters"][0]
    return cluster.get("Status") == "available" and not cluster.get("ReadReplicaIdentifiers")


def main() -> int:
    parser = argparse.ArgumentParser(description="Promote the DR region's Aurora Global Database secondary.")
    parser.add_argument("--global-cluster-id", required=True)
    parser.add_argument("--secondary-cluster-arn", required=True)
    parser.add_argument("--planned", action="store_true", help="Use switchover (no data loss) instead of failover.")
    parser.add_argument("--execute", action="store_true", help="Actually perform the promotion. Default is dry-run.")
    args = parser.parse_args()

    import boto3

    rds_client = boto3.client("rds")
    dry_run = not args.execute

    result = promote(rds_client, args.global_cluster_id, args.secondary_cluster_arn, args.planned, dry_run)

    if not result.would_execute:
        return 0

    print("Waiting for promotion to complete...")
    try:
        wait_for_promotion(rds_client, args.global_cluster_id)
    except PromotionTimeoutError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    secondary_cluster_id = args.secondary_cluster_arn.split(":")[-1]
    if verify_promotion(rds_client, secondary_cluster_id):
        print(f"Promotion verified: '{secondary_cluster_id}' is now writable.")
        return 0

    print(f"WARNING: promotion API succeeded but '{secondary_cluster_id}' does not "
          f"yet look fully promoted; check manually before declaring failover complete.", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
