# Resource Inventory (Phase 1)

Account: <ACCOUNT_ID>
Project tag: emnify-msk-cross-region

## Primary - eu-central-1 (role: primary)
- VPC: <PRIMARY_VPC_ID> (10.10.0.0/16)
- Subnet eu-central-1a: <PRIMARY_SUBNET_1> (10.10.1.0/24)
- Subnet eu-central-1b: <PRIMARY_SUBNET_2> (10.10.2.0/24)
- Subnet eu-central-1c: <PRIMARY_SUBNET_3> (10.10.3.0/24)

## Secondary - eu-west-1 (role: secondary)
- VPC: <SECONDARY_VPC_ID> (10.20.0.0/16)
- Subnet eu-west-1a: <SECONDARY_SUBNET_1> (10.20.1.0/24)
- Subnet eu-west-1b: <SECONDARY_SUBNET_2> (10.20.2.0/24)
- Subnet eu-west-1c: <SECONDARY_SUBNET_3> (10.20.3.0/24)

DNS hostnames + DNS support: enabled on both VPCs.

## Security groups (broker)
- eu-central-1 primary broker SG: <PRIMARY_BROKER_SG_ID> (ingress 9094/9096/9098 from 10.10.0.0/16 + 10.20.0.0/16; self-ref all)
- eu-west-1 secondary broker SG: <SECONDARY_BROKER_SG_ID> (ingress 9094/9096/9098 from 10.10.0.0/16 + 10.20.0.0/16; self-ref all)

## MSK clusters (Provisioned, Standard kafka.m7g.large x3, Kafka 3.9.x.kraft, IAM+SASL/SCRAM, TLS)
- Primary (eu-central-1): arn:aws:kafka:eu-central-1:<ACCOUNT_ID>:cluster/emnify-msk-primary/<PRIMARY_CLUSTER_UUID>-4
- Secondary (eu-west-1): arn:aws:kafka:eu-west-1:<ACCOUNT_ID>:cluster/emnify-msk-secondary/<SECONDARY_CLUSTER_UUID>-4

## Cross-Region VPC peering
- Peering: <PEERING_ID> (eu-central-1 <PRIMARY_VPC_ID> <-> eu-west-1 <SECONDARY_VPC_ID>), status active
- Route eu-central-1 main <PRIMARY_RT_ID> -> 10.20.0.0/16 via pcx
- Route eu-west-1 main <SECONDARY_RT_ID> -> 10.10.0.0/16 via pcx

## Bootstrap brokers (clusters ACTIVE)
- Primary IAM (9098): b-1/b-2/b-3.emnifymskprimary.xxxxxx.c4.kafka.eu-central-1.amazonaws.com:9098
- Primary SASL/SCRAM (9096): ...emnifymskprimary.xxxxxx.c4.kafka.eu-central-1.amazonaws.com:9096
- Secondary IAM (9098): b-1/b-2/b-3.emnifymsksecondary.xxxxxx.c4.kafka.eu-west-1.amazonaws.com:9098
- Secondary SASL/SCRAM (9096): ...emnifymsksecondary.xxxxxx.c4.kafka.eu-west-1.amazonaws.com:9096

## SSM parameter (client redirection)
- Name: /kafka/active/bootstrap (String), created in eu-central-1 and eu-west-1, v1
- Value: primary IAM/9098 bootstrap string (active = primary eu-central-1)

## MSK Replicator prerequisites
- SER IAM role: arn:aws:iam::<ACCOUNT_ID>:role/emnify-msk-replicator-ser (managed policy AWSMSKReplicatorExecutionRole)
- Source cluster resource policy: set (kafka.amazonaws.com: CreateVpcConnection, GetBootstrapBrokers, DescribeClusterV2)
- Source multi-VPC IAM connectivity: UpdateConnectivity started (op ...xxxxxxxx), primary UPDATING
- Replicator to be created in TARGET region eu-west-1 after primary returns ACTIVE

## MSK Replicator (Task 5)
- Name: emnify-msk-repl-a-to-b (created in target region eu-west-1)
- ARN: arn:aws:kafka:eu-west-1:<ACCOUNT_ID>:replicator/emnify-msk-repl-a-to-b/<FWD_REPLICATOR_UUID>-4
- Source: primary eu-central-1 (VpcConfig subnets, no SG); Target: secondary eu-west-1 (subnets + <SECONDARY_BROKER_SG_ID>)
- Settings: TopicNameConfiguration IDENTICAL, TopicsToReplicate .*, CopyTopicConfigurations+CopyACLs true, DetectAndCopyNewTopics true, StartingPosition LATEST; ConsumerGroups .* DetectAndCopyNew true, SynchroniseConsumerGroupOffsets true, ConsumerGroupOffsetSyncMode LEGACY; TargetCompressionType NONE
- State: CREATING (->RUNNING ~30min)

## SASL/SCRAM (Task 1)
- Username: emnify (password stored in Secrets Manager only)
- eu-central-1: KMS key <PRIMARY_SCRAM_KMS_KEY_ID> (alias/emnify-msk-scram), secret arn:aws:secretsmanager:eu-central-1:<ACCOUNT_ID>:secret:AmazonMSK_emnify_msk-<SUFFIX> (associated)
- eu-west-1: KMS key <SECONDARY_SCRAM_KMS_KEY_ID> (alias/emnify-msk-scram), secret arn:aws:secretsmanager:eu-west-1:<ACCOUNT_ID>:secret:AmazonMSK_emnify_msk-<SUFFIX> (associated)

## Failover/Failback scripts (Tasks 2-3)
- scripts/config.env (shared config)
- scripts/failover.sh (phases: pre|cutover|post|status) executable, bash -n OK
- scripts/failback.sh (phases: prepare|drain|cutover|restore|status) executable, bash -n OK
- scripts/README.md (usage)
- Failback prereq staged: secondary multi-VPC IAM + resource policy (op ...xxxxxxxx)

## Monitoring (Task 4)
- SNS topic eu-central-1: arn:aws:sns:eu-central-1:<ACCOUNT_ID>:emnify-msk-alarms (no subscribers yet)
- SNS topic eu-west-1: arn:aws:sns:eu-west-1:<ACCOUNT_ID>:emnify-msk-alarms (no subscribers yet)
- Alarms eu-central-1: emnify-msk-primary-{OfflinePartitions,UnderReplicated,ActiveController}
- Alarms eu-west-1: emnify-msk-secondary-{OfflinePartitions,UnderReplicated,ActiveController}, emnify-msk-repl-a-to-b-{MessageLag(>50k),ReplicatorFailure(>=1)}
- Metrics verified: AWS/Kafka dim \"Cluster Name\" (cluster health) and dim ReplicatorName (replicator)
- TODO (Phase 2): subscribe a paging/email endpoint to the SNS topics

## Test client (Task 5, eu-central-1)
- EC2: <TESTCLIENT_INSTANCE_ID> (t3.micro, AL2023, IMDSv2), tag emnify-msk-testclient
- Public subnet <TESTCLIENT_SUBNET_ID> (10.10.100.0/24), IGW <TESTCLIENT_IGW_ID>, RT <TESTCLIENT_RT_ID> (0.0.0.0/0->IGW, 10.20.0.0/16->pcx)
- Client SG <TESTCLIENT_SG_ID> (egress only, no ingress; access via SSM)
- IAM role emnify-msk-testclient-role, profile emnify-msk-testclient-profile (SSMManagedInstanceCore + kafka-cluster + secrets + kms)
- Scripts on instance: /opt/testclient/producer.py, /opt/testclient/consumer.py (support --auth iam|scram)
- Reaches BOTH clusters (peering route in client RT)

## End-to-end validation (Task 6) RESULTS
- IAM: created topic emnify-e2e-test on primary, produced 10, consumed 10 (OK)
- SCRAM: produced 5 + consumed 15 on primary via SASL/SCRAM user emnify (OK)
- Replication: topic emnify-e2e-test present on secondary (identical name), replicated messages consumed on secondary (OK). Note: forward replicator StartingPosition=LATEST, so only messages produced after topic detection are copied (pre-detection msgs not copied - expected).
- Client lib note: pinned kafka-python==2.0.2 (3.0.11 default broke OAUTHBEARER); IAM token provider subclasses AbstractTokenProvider.

## DR game day (Task 7)
### Failover half (DONE)
- Cutover: SSM /kafka/active/bootstrap set to SECONDARY (eu-west-1 IAM) in both regions
- Client read SSM -> resolved secondary bootstrap -> produced 10 post-failover msgs (ts 1787385839) to secondary + consumed 15 (OK). Post-failover batch exists only on secondary until failback.
### Failback half (PENDING)
- Blocked on secondary multi-VPC IAM pre-stage (UPDATING); then create reverse replicator emnify-msk-repl-b-to-a (~30min), verify post-failover batch lands on primary, cutover SSM->primary, delete reverse replicator.

### Consumer offset-sync resume validation (same group across Regions) - PASS
- Primary group emnify-resume-demo consumed 15 (committed).
- After ~90s offset sync, SAME group on secondary consumed only 10 (the ...839 post-failover batch), starting at NON-ZERO offsets (p1@1,p2@2,p0@2) = resumed from synced position, no reprocessing of the 5 already-consumed (...420) msgs.
- Confirms SynchroniseConsumerGroupOffsets works; apps MUST use the same consumer group ID across Regions (throwaway groups + earliest would reprocess).

### Failback prepare (DONE) - reverse replicator creating
- emnify-msk-repl-b-to-a: arn:aws:kafka:eu-central-1:<ACCOUNT_ID>:replicator/emnify-msk-repl-b-to-a/<BACK_REPLICATOR_UUID>-4 (created in eu-central-1)
- source=secondary (subnets no SG), target=primary (subnets + <PRIMARY_BROKER_SG_ID>), EARLIEST, IDENTICAL, LEGACY offset sync
- Secondary went ACTIVE with multi-VPC IAM enabled (pre-stage complete)
- Pending: ~30min to RUNNING; then verify ...839 batch (10) on primary, cutover SSM->primary, delete reverse replicator, verify forward RUNNING

### Failback (DONE) - full DR cycle complete
- Reverse replicator RUNNING; primary confirmed 25 msgs incl all 10 post-failover (...839) replicated back = no data loss on planned failback
- Cutover: SSM /kafka/active/bootstrap -> primary (both regions)
- Restore: reverse replicator emnify-msk-repl-b-to-a DELETING; forward emnify-msk-repl-a-to-b RUNNING (steady state = single forward replicator)
- GAME DAY RESULT: failover + failback both validated end-to-end; offset-sync resume validated with shared consumer group.

## Status and docs pointers
- Phase 1: COMPLETE. Phase 2 (hardening): OPTIONAL, not implemented (see plan.md).
- Guides: README.md (root), plan.md, docs/design.md, docs/setup-instructions.md, docs/failover-playbook.md, docs/failback-playbook.md.
- Sample clients: scripts/testclient/producer.py, scripts/testclient/consumer.py (also on the test EC2 at /opt/testclient).
- RESOURCES RETAINED for review/walkthrough: no resources deleted or terminated. Test client <TESTCLIENT_INSTANCE_ID> left running. When ready to tear down, remove in reverse order (replicators, then clusters, secrets/KMS, peering/routes, SGs, subnets/IGW, VPCs, IAM roles, SNS/alarms, EC2).

## SNS alarm subscriptions
- <OPERATOR_EMAIL> subscribed to emnify-msk-alarms in eu-central-1 and eu-west-1 (email protocol).
- STATUS: pending confirmation - must click the confirm link in the two AWS emails before notifications are delivered.

## Teardown
- scripts/teardown.sh (executable, requires --yes). Deletes in dependency order: replicators -> EC2 -> clusters -> SSM/SNS/alarms -> secrets/KMS(scheduled 7d) -> peering -> testclient net -> SGs(retry) -> subnets/VPCs -> IAM. Best-effort + idempotent (re-run if SG/subnet/VPC skipped while ENIs release). NOT run yet.

## Update log
- SNS subscription CONFIRMED: <OPERATOR_EMAIL> is active on emnify-msk-alarms in both Regions; alarms now deliver email.
- Test client <TESTCLIENT_INSTANCE_ID> verified to contain the apps and dependencies:
  - /opt/testclient/producer.py and /opt/testclient/consumer.py (synced identical to scripts/testclient/ in repo, incl. consumer --offset earliest|latest)
  - Python 3.9.25; pip: kafka-python==2.0.2, aws-msk-iam-sasl-signer-python==1.0.2, boto3

## SASL/SCRAM secrets: created independently (not replicated)
- The two AmazonMSK_emnify_msk secrets were created independently per Region with identical values, each with a Region-local CMK. DescribeSecret shows PrimaryRegion/ReplicationStatus null (no cross-Region replication).
- Rotation must be applied in both Regions. Optional alternative: Secrets Manager cross-Region replication (auto-propagates rotation).

---
Doc metadata: owner emnify-msk-cross-region; last updated 2026-08-22. Change history in CHANGELOG.md.
