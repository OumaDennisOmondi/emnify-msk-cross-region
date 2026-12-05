# Failover Playbook (promote SECONDARY / eu-west-1)

Use when the primary Region (eu-central-1) is impaired and you need to redirect traffic to the standby. An unplanned failover may lose a small tail of un-replicated messages (replication is asynchronous). Scripts perform the AWS actions; operators start/stop applications between phases.

Prerequisites: AWS CLI v2 with credentials for account <ACCOUNT_ID>; scripts/config.env present.

## Steps

1. Assess. Run:

    ./scripts/failover.sh pre

   Shows forward replicator state, secondary cluster state, and the current SSM value.

2. Stop producers/consumers on the PRIMARY (best effort; may fail if the Region is impaired). This is a manual application step.

3. Cut over the endpoint:

    ./scripts/failover.sh cutover

   Sets SSM /kafka/active/bootstrap to the secondary IAM bootstrap string in both Regions.

4. Start/restart applications so they re-read SSM and connect to the SECONDARY. Manual application step. Consumers must keep the SAME group id so offset sync lets them resume near where they left off.

5. Confirm:

    ./scripts/failover.sh post

   Prints the SSM value now in effect. Note the possible small tail data loss.

## Validation

- Consume the affected topics on the secondary with the app group id; confirm processing resumes.
- Watch replicator and cluster CloudWatch alarms (SNS topic emnify-msk-alarms).

## Notes

- Switching is manual/human-initiated by design to avoid split-brain.
- When the primary Region recovers, proceed to docs/failback-playbook.md.

## Failover decision criteria

Declare a failover only when the primary Region is genuinely impaired, not for transient blips. Reasonable triggers:
- Primary cluster ActiveController alarm firing, or OfflinePartitions/UnderReplicated sustained above 0, with clients unable to produce/consume.
- AWS reports an eu-central-1 MSK or broad Regional service event affecting the workload.
- Sustained client-side connectivity failure to the primary bootstrap that is not a client or network change on your side.

Before declaring: confirm the secondary cluster is ACTIVE and the forward replicator was RUNNING (so the standby holds recent data). Get an explicit human go-ahead; failover is intentionally manual to avoid split-brain.

## Abort / rollback (failover)

- Before cutover (SSM not yet flipped): abort by doing nothing. Applications remain on the primary. No rollback needed.
- After cutover but before restarting apps: to abort, run failover.sh cutover-equivalent in reverse by setting SSM back to the primary (or run failback.sh cutover). Since no producers have written to the secondary yet, there is nothing to reconcile.
- After apps started on the secondary: you have committed to the secondary. Do not flip back ad hoc (data has been written on the secondary). Return to the primary only via the full failback playbook, which brings that data back first.
- If consumers do not resume on the secondary: verify they use the same group id, that IAM/SCRAM auth works from the secondary, and that offset sync had time to propagate (about 90s observed). As a fallback, consume from earliest (accepting reprocessing) to restore service, then reconcile.

---
Doc metadata: owner emnify-msk-cross-region; last updated 2026-08-22. Change history in CHANGELOG.md.
