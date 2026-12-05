# Failback Playbook (return to PRIMARY / eu-central-1)

Use after the primary Region recovers, to move traffic back from the secondary. A planned failback should incur no data loss. It brings back data produced on the secondary during the outage via a reverse replicator, then returns clients to the primary.

Prerequisite: the SECONDARY cluster must have multi-VPC IAM connectivity ON and a resource-based policy (pre-staged in this project). Scripts perform AWS actions; operators start/stop applications between phases.

## Steps

1. Prepare reverse replication:

    ./scripts/failback.sh prepare

   Creates reverse replicator emnify-msk-repl-b-to-a (secondary to primary) with StartingPosition EARLIEST, identity names, LEGACY offset sync. It is created in the target Region (eu-central-1) and takes about 30 minutes to reach RUNNING.

2. Wait until it has caught up: monitor the MessageLag metric (CloudWatch namespace AWS/Kafka, dimension ReplicatorName=emnify-msk-repl-b-to-a) until it is near 0.

3. Stop producers on the SECONDARY and start producers on the PRIMARY. Manual application step.

4. Drain consumers:

    ./scripts/failback.sh drain

   Wait until your consumers MaxOffsetLag on the SECONDARY reaches 0 (all data processed).

5. Stop consumers on the SECONDARY. Manual application step.

6. Cut over the endpoint back to the primary:

    ./scripts/failback.sh cutover

   Sets SSM /kafka/active/bootstrap to the primary IAM bootstrap string in both Regions.

7. Start applications so they re-read SSM and connect to the PRIMARY. Manual application step.

8. Restore steady state:

    ./scripts/failback.sh restore

   Prompts to delete the reverse replicator and verifies the forward replicator (emnify-msk-repl-a-to-b) is RUNNING. Steady state is a single forward replicator.

## Validation

- Before cutover, confirm the data produced on the secondary during the outage is present on the primary (consume with a verification group).
- After cutover, confirm applications resume on the primary with the shared group id.

## Notes

- Loop prevention: with identity names, MSK Replicator filters records that already originated from the other cluster, so the EARLIEST reverse scan is safe. You still pay data-processing for the scan (track ReplicatorBytesInPerSec).
- Keep only one active replicator direction in steady state.

## Failback decision criteria

Start failback only when the primary Region is healthy again (clusters ACTIVE, alarms clear) and you have a maintenance window. Failback is planned and should incur no data loss; do not rush it during instability.

Pre-checks: primary cluster ACTIVE with multi-VPC IAM connectivity ON and its resource policy present (pre-staged); the reverse replicator can be created; there is capacity for the EARLIEST reverse scan.

## Abort / rollback (failback)

- prepare stage (reverse replicator creating/catching up): safe to abort. Traffic is still on the secondary. Delete the reverse replicator (failback.sh restore prompts to delete it) and stay on the secondary. No data impact.
- If MessageLag never reaches ~0: do NOT cut over. Investigate replicator status (FAILED?), source multi-VPC connectivity, and the SER policy. Stay on the secondary until lag drains.
- After cutover to primary (SSM flipped, apps restarting): if the primary misbehaves, you can return to the secondary via the failover playbook (the secondary still holds the data). Avoid oscillating; stabilize first.
- restore stage: only delete the reverse replicator after confirming the primary has the failover-window data and clients are healthy on the primary. Verify the forward replicator returns to RUNNING; if not, recreate it before considering failback complete.
- Loop safety: never run both replicators over the same topics indefinitely. In steady state keep only the forward replicator.

---
Doc metadata: owner emnify-msk-cross-region; last updated 2026-08-22. Change history in CHANGELOG.md.
