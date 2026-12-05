# emnify Cross-Region MSK Active/Passive DR

A cross-Region Amazon MSK disaster-recovery setup in active/passive mode: an active primary cluster in eu-central-1 replicating to a warm standby in eu-west-1 via MSK Replicator, with scripted failover and failback and an SSM-based client redirection parameter.

Account: <ACCOUNT_ID>. Auth: IAM (port 9098) and SASL/SCRAM (port 9096), both over TLS.

## Architecture at a glance

- Primary: MSK cluster emnify-msk-primary in eu-central-1 (VPC 10.10.0.0/16).
- Standby: MSK cluster emnify-msk-secondary in eu-west-1 (VPC 10.20.0.0/16).
- Replication: MSK Replicator emnify-msk-repl-a-to-b (identity topic names, consumer offset sync LEGACY). A reverse replicator emnify-msk-repl-b-to-a is created only during failback.
- Client redirection: SSM parameter /kafka/active/bootstrap (present in both Regions) holds the active bootstrap string. Applications read it at startup.
- Connectivity: cross-Region VPC peering (non-overlapping CIDRs). PrivateLink multi-NLB is documented as an alternative.
- Test client: an EC2 (t3.micro) in the primary VPC, accessed via SSM Session Manager, with producer.py and consumer.py.

## Accessing the resources

Key identifiers are in docs/resource-ids.md. Highlights:

- Primary cluster ARN: arn:aws:kafka:eu-central-1:<ACCOUNT_ID>:cluster/emnify-msk-primary/<PRIMARY_CLUSTER_UUID>-4
- Secondary cluster ARN: arn:aws:kafka:eu-west-1:<ACCOUNT_ID>:cluster/emnify-msk-secondary/<SECONDARY_CLUSTER_UUID>-4
- Forward replicator: emnify-msk-repl-a-to-b (eu-west-1)
- Test client EC2: <TESTCLIENT_INSTANCE_ID> (eu-central-1)
- SASL/SCRAM user: emnify (password stored only in Secrets Manager: AmazonMSK_emnify_msk in each Region)

### Connect to the test client (no SSH; via SSM)

    aws ssm start-session --target <TESTCLIENT_INSTANCE_ID> --region eu-central-1

The sample clients live at /opt/testclient on the instance and in scripts/testclient in this repo. The instance role grants Kafka access to both clusters plus read of the SCRAM secret.

### Get the active bootstrap string (what apps should read)

    aws ssm get-parameter --name /kafka/active/bootstrap --region eu-central-1 --query Parameter.Value --output text

### Get bootstrap brokers directly

    aws kafka get-bootstrap-brokers --region eu-central-1 --cluster-arn <PRIMARY_ARN>

Use BootstrapBrokerStringSaslIam (9098) for IAM or BootstrapBrokerStringSaslScram (9096) for SASL/SCRAM.

## Running the sample clients

Install deps once: pip3 install kafka-python==2.0.2 aws-msk-iam-sasl-signer-python boto3. Note: pin kafka-python 2.0.2; newer 3.x broke the OAUTHBEARER token provider used for IAM.

Produce with IAM (default auth):

    python3 producer.py --bootstrap "$BOOT" --topic emnify-e2e-test --count 10

Consume with IAM (offset defaults to earliest; use the SAME group across Regions):

    python3 consumer.py --bootstrap "$BOOT" --topic emnify-e2e-test --group my-app --offset earliest

Produce/consume with SASL/SCRAM (fetches creds from the secret):

    python3 producer.py --bootstrap "$SCRAM_BOOT" --topic emnify-e2e-test --auth scram --region eu-central-1 --secret-arn <SECRET_ARN>
    python3 consumer.py --bootstrap "$SCRAM_BOOT" --topic emnify-e2e-test --auth scram --region eu-central-1 --secret-arn <SECRET_ARN> --group my-app

Important: consumers must use the same group id in both Regions so MSK consumer-offset sync lets them resume without reprocessing. Throwaway groups with --offset earliest will reprocess the whole topic.

## How this was built (flow of actions taken)

1. VPCs and subnets: created VPC 10.10.0.0/16 (eu-central-1) and 10.20.0.0/16 (eu-west-1), three AZ subnets each, DNS support and hostnames enabled.
2. Security groups: broker SGs allowing 9094/9096/9098 from both cluster CIDRs plus a self-reference for inter-broker traffic.
3. Cross-Region VPC peering: created and accepted; added routes to each VPC main route table for the peer CIDR.
4. MSK clusters: provisioned emnify-msk-primary and emnify-msk-secondary (Kafka 3.9.x.kraft, 3 x kafka.m7g.large, IAM + SASL/SCRAM, TLS in transit and at rest, PER_BROKER monitoring).
5. SASL/SCRAM: created a customer-managed KMS key per Region, an AmazonMSK_ secret (user emnify) in each Region, and associated them to the clusters.
6. Forward replicator: created emnify-msk-repl-a-to-b in the target Region (eu-west-1) with identity topic names, offset sync (LEGACY), copy topic configs and ACLs. Prerequisites: multi-VPC IAM connectivity on the source cluster, a resource policy allowing kafka.amazonaws.com, and a service execution role (emnify-msk-replicator-ser).
7. Failback readiness: enabled multi-VPC IAM connectivity and a resource policy on the secondary too, so the reverse replicator can be created quickly during failback.
8. Client redirection: created SSM parameter /kafka/active/bootstrap in both Regions, seeded with the primary IAM bootstrap string.
9. Monitoring: SNS topic emnify-msk-alarms per Region and CloudWatch alarms for replicator MessageLag and ReplicatorFailure, and cluster OfflinePartitions, UnderReplicated, ActiveController.
10. Test client: an EC2 in the primary VPC (public subnet + internet gateway for SSM and package installs, egress-only SG), with producer.py and consumer.py.
11. Validation: produced and consumed over IAM and over SASL/SCRAM on the primary; confirmed identical-name replication to the secondary; validated consumer-offset resume with a shared group.
12. DR game day: performed failover (SSM to secondary, produced on secondary) and failback (reverse replicator brought the data back, SSM to primary, reverse replicator deleted). No data loss on planned failback.

For the exact commands and the running log, see docs/setup-instructions.md and docs/resource-ids.md.

## Failover and failback

- Scripts: scripts/failover.sh and scripts/failback.sh (phased; operators do application start/stop between phases).
- Playbooks: docs/failover-playbook.md and docs/failback-playbook.md.

## Phase 2 (optional hardening)

Phase 1 (this deployment) is complete. Phase 2 is optional and not implemented. It would add: cross-Region schema registry availability, SNS alarm subscriptions and SLOs/paging, capacity and Kafka-quota load testing, IaC and drift detection, consumer idempotency review, recurring DR drills, and a cost model. See plan.md and docs/design.md.

## Cost and cleanup note

This stack runs two 3-broker MSK clusters plus a test EC2 and incurs ongoing cost. Resources are intentionally retained for review and walkthrough. See docs/resource-ids.md for the full inventory when you are ready to tear down.

## Update
- Monitoring: <OPERATOR_EMAIL> email subscription to the emnify-msk-alarms SNS topics is CONFIRMED in both Regions, so cluster-health and replicator alarms now notify by email.
- Test client <TESTCLIENT_INSTANCE_ID> contains the sample apps and dependencies at /opt/testclient (producer.py, consumer.py; kafka-python==2.0.2, aws-msk-iam-sasl-signer-python, boto3), synced identical to scripts/testclient/ in this repo.

---
Doc metadata: owner emnify-msk-cross-region; last updated 2026-08-22. Change history in CHANGELOG.md.

## Documentation index (complete)

Entry points and all current docs/artifacts:

- README.md: this guide (resource access + build flow).
- plan.md: phased plan (Phase 1 done; Phase 2 optional).
- CHANGELOG.md: change history.
- resources.env: canonical machine-readable resource inventory (sourced by teardown).
- docs/design.md: design decisions, architecture diagram, measured RPO/RTO, addenda (secrets, at-rest encryption).
- docs/setup-instructions.md: end-to-end provisioning steps.
- docs/resource-ids.md: resource inventory + running action log.
- docs/encryption.md: encryption as-built (in-transit TLS, at-rest AWS-managed key, SCRAM CMK) + CMK option.
- docs/known-limitations.md: gotchas (kafka-python pin, LATEST topic-detection lag, opt-in Region, SCRAM/ACL, etc.).
- docs/improvements.md: implementation improvements backlog (not implemented).
- docs/automated-failover.md: design for health-check-driven automated failover (not implemented).
- docs/schema-registry.md: cross-Region schema registry strategy (not implemented).
- docs/failover-playbook.md, docs/failback-playbook.md: DR runbooks with decision criteria + abort/rollback.
- scripts/: config.env, failover.sh, failback.sh, teardown.sh, README.md, testclient/{producer.py, consumer.py}.
- terraform/: as-built codification (NOT applied); see terraform/README.md.
