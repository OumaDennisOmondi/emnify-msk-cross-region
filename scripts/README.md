# Failover / Failback runbook scripts

Phased scripts for the AWS-side actions of cross-Region MSK active/passive DR. Application start/stop is manual (operator performs it between phases). Requires AWS CLI v2 and credentials for account <ACCOUNT_ID>. Shared config is in config.env.

## Failover (promote SECONDARY / eu-west-1)
1. ./failover.sh pre      # show state; then STOP producers/consumers on PRIMARY (best effort)
2. ./failover.sh cutover  # points SSM /kafka/active/bootstrap to SECONDARY in both Regions
3. (manual) start/restart apps so they read SSM and connect to SECONDARY
4. ./failover.sh post     # summary; note possible small tail data loss (async replication)

## Failback (return to PRIMARY / eu-central-1)
1. ./failback.sh prepare  # creates reverse replicator SECONDARY-to-PRIMARY (EARLIEST, IDENTICAL, LEGACY); wait until MessageLag ~0
2. (manual) stop producers on SECONDARY, start on PRIMARY
3. ./failback.sh drain    # wait for consumer MaxOffsetLag on SECONDARY to reach 0
4. (manual) stop consumers on SECONDARY
5. ./failback.sh cutover  # points SSM back to PRIMARY in both Regions
6. (manual) start apps (now read PRIMARY)
7. ./failback.sh restore  # deletes reverse replicator; verifies forward replicator RUNNING

## Notes
- Failback prerequisite: SECONDARY cluster must have multi-VPC IAM connectivity ON and a resource-based policy (pre-staged).
- One active replicator direction at a time (forward in steady state; reverse only during failback) to avoid loops.
- The status subcommand on either script prints current state.
