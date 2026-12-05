# Cross-Region Amazon MSK Active/Passive DR: End-to-End Setup Instructions

Status: Draft
Scope: Provision and operate a cross-Region active/passive MSK deployment with MSK Replicator, VPC peering, SSM-based client redirection, and scripted failover/failback. See design.md for decisions and rationale.

## 0. Conventions and placeholders

- REGION_A: primary Region (active). REGION_B: secondary Region (standby).
- ACCOUNT_ID: the single AWS account holding both clusters (required for MSK-to-MSK replication).
- CLUSTER_A_ARN, CLUSTER_B_ARN: MSK cluster ARNs.
- Auth: IAM (port 9098) and SASL/SCRAM (port 9096), both over TLS.

## 1. Prerequisites

1. One AWS account for both clusters (MSK-to-MSK replication requires same account).
2. Choose REGION_A and REGION_B from the MSK Replicator supported Regions list.
3. CIDR planning: the application VPC(s) and both cluster VPCs must have non-overlapping CIDR blocks (required for VPC peering). Record all CIDRs and confirm no overlap before provisioning. If an overlap is unavoidable, use the PrivateLink alternative in the Appendix.
4. Per-Region customer-managed KMS key for encryption at rest.
5. IAM permissions to create MSK clusters, replicators, VPC peering, SSM parameters, and IAM roles.

## 2. Provision the primary MSK cluster (REGION_A)

1. Deploy the cluster via IaC with the chosen broker type/size, Kafka version, encryption in transit enabled, and both IAM and SASL/SCRAM authentication enabled.
2. Enable enhanced monitoring.
3. Create in-scope topics (or allow application auto-creation per your policy).
4. Verify health: ActiveControllerCount = 1, UnderReplicatedPartitions = 0, OfflinePartitionsCount = 0.
5. Smoke test: authenticate with IAM and with SASL/SCRAM and produce/consume a test topic.

## 3. Provision the standby MSK cluster (REGION_B)

1. Deploy from the same IaC template with REGION_B parameters. Match broker sizing and count to REGION_A so B can absorb full production load.
2. Configure the per-Region KMS key and enable the same auth modes and encryption.
3. Verify health and run the same authenticated smoke test as REGION_A.

## 4. Secrets and KMS parity

1. Create a customer-managed KMS key in each Region.
2. Create AmazonMSK_-prefixed SASL/SCRAM secrets in Secrets Manager, encrypted with a customer-managed key, and associate them with the cluster in each Region.
3. Create the AmazonMSK_ secret independently in each Region with identical username/password values (as-built), each encrypted with a Region-local CMK. Alternatively use Secrets Manager cross-Region replication so rotation propagates automatically (see docs/encryption.md).
4. Deploy IAM access-control policies for clients in both Regions.

## 5. Cross-Region VPC peering (primary connectivity)

1. Create cross-Region VPC peering connections between the application VPC(s) and each cluster VPC, and accept them.
2. Update route tables on both sides to route the peer CIDR ranges.
3. Update broker security groups to allow inbound 9096 (SASL/SCRAM) and 9098 (IAM) from the peer CIDR ranges.
4. DNS: rely on standard public resolution of broker DNS names to private IPs; no private hosted zone is required for peering.
5. Validate: from an application host in REGION_A, resolve and connect to a REGION_B broker (and vice versa) over the private path with both IAM and SASL/SCRAM.

## 6. Create the MSK Replicator (A to B)

Create the replicator with these settings (console or IaC):
- Source: CLUSTER_A_ARN. Target: CLUSTER_B_ARN.
- Topic name configuration: IDENTICAL ("Keep the same topics name").
- TopicsToReplicate: your topic regex. ConsumerGroupsToReplicate: your consumer group regex.
- DetectAndCopyNewTopics: true. DetectAndCopyNewConsumerGroups: true.
- CopyTopicConfigurations: true. CopyAccessControlListsForTopics: true.
- SynchroniseConsumerGroupOffsets: true. ConsumerGroupOffsetSyncMode: LEGACY.
- ServiceExecutionRoleArn: the replicator service execution role.
- Provide SASL/SCRAM secret ARNs where applicable.

Verify: produce to A, confirm same-named topics and messages appear on B, and confirm offsets appear in B __consumer_offsets. Check replication metrics (MessageLag, ReplicatorThroughput) are healthy.

## 7. Schema registry cross-Region availability

If producers/consumers use schemas, ensure the standby Region resolves the same schema IDs:
1. For Glue Schema Registry, set up a controlled sync of registries and schema versions between Regions so IDs align.
2. For a Confluent-style registry, replicate the _schemas topic or run a registry in the standby.
3. Validate: produce schema-encoded data in A, fail over, and confirm a consumer in B deserializes correctly.

## 8. SSM parameter and client bootstrap configuration

1. Create an SSM parameter, for example /kafka/active/bootstrap, seeded with the REGION_A bootstrap string (real broker DNS names for your auth port).
2. Grant clients ssm:GetParameter in both Regions.
3. Configure clients to read the parameter at startup and use it as bootstrap.servers. Optionally, refresh on reconnect to avoid a restart at failover.

## 9. Failover (unplanned) using the failover script

Phased script (operator performs the manual application steps between phases):
1. pre: capture replication state/lag if reachable.
2. Manual: attempt to stop producers/consumers on REGION_A (best effort).
3. cutover: script updates the SSM parameter to the REGION_B bootstrap string.
4. Manual: start/restart producers and consumers so they read REGION_B; they resume from replicated offsets.
5. post: script reports status. Note: some tail data loss is possible due to async replication.

## 10. Failback using the failback script

Phased script following the AWS failback runbook:
1. prepare: create reverse replicator R2 (B to A), starting position EARLIEST, topic names IDENTICAL, offset sync on; poll MessageLag until 0.
2. Manual: stop producers on B; start producers on A.
3. drain: wait for consumers MaxOffsetLag on B to reach 0.
4. Manual: stop consumers on B; start consumers on A.
5. restore: delete R2; verify R1 (A to B) is RUNNING with ReplicatorThroughput greater than 0.

Note: R2 uses EARLIEST; MSK Replicator auto-filters already-replicated messages (loop prevention). Track ReplicatorBytesInPerSec for the scan cost.

## 11. Monitoring and alarms

Dashboards and alarms on: MessageLag, replication latency, ReplicatorThroughput, ReplicatorBytesInPerSec, MaxOffsetLag, ActiveControllerCount, UnderReplicatedPartitions, OfflinePartitionsCount, disk, and CPU. Wire replication-lag and replicator-failure alarms to paging. Tie thresholds to the RPO/RTO SLOs.

## 12. DR drill and validation

1. Run a scheduled failover then failback with test load.
2. Validate consumer resume, bounded duplicates, and (for planned failback) no data loss.
3. Record achieved RPO/RTO and observed duplicate counts.

## Appendix A: PrivateLink multiple-NLB alternative (if CIDRs overlap)

If VPC CIDRs overlap or the number of client VPCs grows large, replace Section 5 with AWS PrivateLink (multiple-NLB pattern):
1. Front each broker with an internal NLB (listener on the auth port), one target group per broker.
2. Create a VPC endpoint service per broker; opt into cross-Region PrivateLink on the endpoint service and on the consumer VPC endpoint.
3. In each client VPC, create interface VPC endpoints to those services.
4. Create a Route 53 private hosted zone named kafka.<cluster-region>.amazonaws.com with alias records mapping each broker real DNS name to the corresponding endpoint, so TLS/IAM/SCRAM hostname verification works.
5. Validate cross-Region produce/consume as in Section 5.

Tradeoffs: per-broker NLB and interface-endpoint cost, inter-Region data transfer, IPv4-only endpoints. Advantage: allows overlapping CIDRs. See design.md reference [5].

