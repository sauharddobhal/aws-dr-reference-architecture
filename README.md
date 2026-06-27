# aws-dr-reference-architecture

**A multi-region disaster recovery pattern for AWS workloads, targeting RPO under 15
minutes and RTO under 1 hour: Aurora Global Database for the data tier, S3 Cross-Region
Replication with Replication Time Control for object storage, AWS Backup with
cross-region copy for governance, and Route 53 health-check failover plus a tested
failover orchestration script for the recovery side of the equation.**

This is a generalized reference architecture, not tied to any real employer's accounts,
regions, or workloads. No real account IDs, ARNs, or data are included anywhere here.

---

## Why RPO and RTO need to be argued, not asserted

"RPO under 15 minutes, RTO under 1 hour" is a number that's easy to put in a slide and
hard to actually back up. This README is built around making that number an argument
with a chain of evidence behind it, not a claim, since that's the actual difference
between a DR architecture and a DR aspiration.

### RPO: how much data could be lost

| Component | Mechanism | Real RPO contribution |
|---|---|---|
| Database | Aurora Global Database, storage-based replication | Typically **under 1 second** of replication lag in steady state; AWS does not provide a hard SLA on this number, it depends on cross-region network conditions, but sub-second is the documented typical case, not a best-case outlier |
| Object storage | S3 Cross-Region Replication **with Replication Time Control (RTC)** | AWS's actual SLA: **99.9% of objects replicated within 15 minutes**. Standard CRR without RTC has no SLA at all, just "typically minutes"; RTC is the specific feature that turns that into a number worth quoting in an RPO target |
| Backups | AWS Backup, cross-region copy, scheduled | Bounded by backup frequency, not continuous; a 15-minute RPO target means backups alone cannot be the only mechanism, they're the governance/compliance layer here, not the primary RPO driver |

The 15-minute RPO target is realistic **because of S3 RTC's explicit SLA**, with the
database tier comfortably beating it. If this architecture used standard S3 CRR instead
of RTC, the RPO claim would be unsupported, "typically minutes" is not the same
statement as "15 minutes," and the difference matters.

### RTO: how long until the system is back up in the DR region

| Phase | Mechanism | Realistic time contribution |
|---|---|---|
| Detection | Route 53 health check, 30s interval, 3-failure threshold | ~90 seconds to declare the primary unhealthy |
| Database promotion | Aurora Global Database managed planned failover, or unplanned failover via `failover-global-cluster` | AWS documents managed planned failover as typically **under 1 minute**; unplanned failover (the real disaster case, not a planned drill) can take **several minutes** depending on replication lag at the moment of failure, this is the single biggest source of RTO uncertainty in this whole architecture, and it's stated as a range here, not a point estimate, deliberately |
| DNS cutover | Route 53 failover routing policy, low TTL | TTL plus client-side DNS caching behavior; assume a few minutes for full propagation, longer for clients that cache more aggressively than the TTL suggests |
| Application reconnect | App-tier reconnect to new Aurora endpoint | Seconds to low minutes, depends on connection pooling configuration |
| **Total realistic range** | | **Roughly 10-20 minutes for a clean failover, with up to the 1-hour target as headroom for a messier real incident** (partial replication lag, a health check flapping before settling, manual judgment calls before triggering failover) |

The honest takeaway: a clean, well-drilled failover should land well inside 1 hour with
margin to spare. The 1-hour target isn't tight because the mechanics are slow, it's
generous because real incidents are messier than the happy path, and that margin is
deliberate, not padding.

## Architecture

```mermaid
flowchart TD
    subgraph Primary["Primary region"]
        A1[Aurora Global Database<br/>primary cluster]
        A2[S3 bucket]
        A3[Route 53 health check]
    end

    subgraph DR["DR region"]
        B1[Aurora Global Database<br/>secondary cluster, read-only]
        B2[S3 bucket<br/>CRR + Replication Time Control]
        B3[Promoted to writable<br/>on failover]
    end

    A1 -->|sub-second replication, typical| B1
    A2 -->|RTC, 15min/99.9% SLA| B2
    A3 -->|unhealthy| DNS[Route 53 failover routing<br/>switches automatically]
    A3 -->|triggers human decision| FAILOVER[Failover orchestration script]
    FAILOVER -->|1. promote global cluster| B1
    B1 --> B3
    FAILOVER -->|2. wait + verify| VERIFY[Confirm DR cluster is writable]
    DNS -. serves DR region once B3 is healthy .-> B3

    BACKUP[AWS Backup<br/>scheduled, cross-region copy] -. governance, not primary RPO mechanism .-> Primary
    BACKUP -.-> DR
```

### Components

| Component | Terraform module | Role |
|---|---|---|
| Database replication | `terraform/modules/aurora-global` | Aurora Global Database: primary cluster + cross-region secondary |
| Object storage replication | `terraform/modules/s3-replication` | S3 CRR with Replication Time Control between two regional buckets |
| Backup governance | `terraform/modules/cross-region-backup` | AWS Backup plan with cross-region copy and vault lock |
| Failover detection/cutover | `terraform/modules/failover-dns` | Route 53 health check and failover routing policy (DNS switches automatically based on health check status, no manual step) |
| Failover orchestration | `scripts/failover/` | Tested Python script: promotes the Global Database secondary, waits for completion, verifies |
| DR readiness check | `scripts/dr_readiness/` | Reports the actual current RPO from real CloudWatch metrics, not the planning-time target |

## What's a realistic pattern vs. what's simplified for this portfolio

**Realistic / representative of real production patterns:**
- Choosing Aurora Global Database over cross-region read replicas is the right call for
  this RPO target specifically: Global Database's storage-based replication is
  materially faster and more consistent than logical replication-based cross-region
  read replicas, which is the actual reason to prefer it here, not just "it's newer."
- Specifically requiring S3 Replication Time Control rather than standard CRR is the
  detail that makes the RPO claim defensible instead of aspirational; this is the kind
  of distinction that's easy to gloss over in a slide and easy to get wrong in practice.
- Treating unplanned database failover time as a range with real uncertainty, rather
  than a single confident number, reflects how this actually behaves in production:
  managed planned failovers (drills) are fast and predictable, real unplanned failovers
  during an actual regional event are not.
- AWS Backup as a governance/compliance layer distinct from the primary RPO mechanism
  is a real distinction organizations get wrong, treating "we have backups" as
  equivalent to "we have a 15-minute RPO," which it is not on its own.

**Simplified for portfolio purposes:**
- This repo does not stand up an actual application/compute tier in two regions, only
  the data-replication and failover-orchestration layers. A real DR architecture also
  needs compute capacity (warm standby or pilot light) ready in the DR region, which is
  workload-specific and out of scope here; pair this with a compute architecture like
  `wordpress-high-traffic-aws`'s pattern, replicated into a second region, for a
  complete picture.
- The failover script automates database promotion and verification; it does not
  automate the human decision of *whether* to fail over, and it does not touch DNS
  directly either, that's the failover-dns module's health-check-driven failover
  routing policy, which switches on its own once the primary is unhealthy. The decision
  of whether a regional event is real versus a transient blip stays a human
  responsibility deliberately, an automated system triggering a full regional failover
  on its own is a much bigger blast radius than anything else in this portfolio and is
  not something this repo attempts.
- `environments/example` uses placeholder regions, account references, and bucket
  names; nothing here points at a real AWS account.
- Failback (returning to the original primary region after a failover) is documented
  in the README, not automated. It's a real, commonly-overlooked gap in how DR is
  usually presented, asymmetric with failover in a way that matters: the old primary
  region's cluster has to resynchronize before it can take writes again, and that
  resync isn't a step a script should rush through under the same time pressure that
  justified the original failover.

## Tech stack

`Terraform >= 1.5` · `Aurora Global Database` · `Amazon S3` (Cross-Region Replication,
Replication Time Control) · `AWS Backup` · `Amazon Route 53` · `Python` · `boto3`

## Setup

```bash
git clone https://github.com/sauharddobhal/aws-dr-reference-architecture.git
cd aws-dr-reference-architecture
cd terraform/environments/example
cp terraform.tfvars.example terraform.tfvars   # fill in your own regions, domain, etc.
cp backend.tf.example backend.tf               # point at your own state backend
terraform init
terraform plan
```

This deploys resources in two regions; both provider configurations need valid
credentials for their respective regions.

### Running the failover script

```bash
cd scripts/failover
pip install -r requirements.txt
python failover.py --global-cluster-id my-global-cluster --dry-run
```

Defaults to `--dry-run`, which prints every step it would take without calling any
AWS API that changes state. Pass `--execute` deliberately to actually run a failover.
Pass `--planned` to use AWS's `switchover_global_cluster` API (no data loss, intended
for drills and regional rotation) instead of the default `failover_global_cluster`
with `AllowDataLoss=True` (the real unplanned-disaster operation).

### Running the DR readiness check

```bash
cd scripts/dr_readiness
python check_readiness.py \
  --secondary-cluster-id my-secondary-cluster \
  --source-bucket my-source-bucket --destination-bucket my-dest-bucket --s3-rule-id my-rule \
  --backup-vault-name my-backup-vault
```

Run this against your real account to see the actual current RPO, not the planning-time
target, before you ever need to fail over for real. See "DR readiness check" in the
component table above for why this exists and what it deliberately excludes (backup
age) from the RPO estimate.

### Failing back after a failover

Failover is the easy direction. Failback, returning to the original primary region once
it's healthy again, is harder and more commonly overlooked, and it's worth understanding
why before you actually need to do it under pressure:

1. **The old primary is now stale.** After a failover, the region you failed away from
   has an Aurora cluster that's behind on writes, by definition, that's the data loss
   `AllowDataLoss=True` accepted. It cannot simply resume being primary; first it has to
   be re-added to the global cluster as a secondary and resynchronized from the new
   primary (the former DR region). This is the reverse of the original topology, not a
   straightforward undo.
2. **Use a switchover, not a failover, to go back.** Once the old primary region's
   cluster has rejoined the global cluster and caught up, returning to it is a planned
   operation with no data loss, the right tool is `switchover_global_cluster`
   (`failover.py --planned`), run deliberately during a maintenance window, not in a
   hurry.
3. **S3 replication direction needs to be reconsidered too.** The `s3-replication`
   module replicates one direction, primary to secondary. After a real failover, new
   writes are landing in what was the secondary region; failing back cleanly means
   making sure replication has caught the DR region's bucket up to the primary's before
   reversing direction, or you'll lose whatever was written during the DR period.
4. **This repo does not automate failback.** Deliberately: failback happens under far
   less time pressure than failover (the crisis is over by definition once you're
   failing back), and it's exactly the kind of operation that benefits from a human
   checking real replication state at each step rather than a script chaining actions
   together. Use the DR readiness check to confirm the old primary region has actually
   caught up before initiating a switchover back to it.

### Running tests

```bash
cd scripts
pytest tests/
```

### Validating Terraform without AWS credentials

```bash
terraform fmt -check -recursive
terraform validate   # requires `terraform init` to have completed
```

## License

MIT, see `LICENSE`.
