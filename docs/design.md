# Cross-Region Amazon MSK Active/Passive DR: Design Document

Status: Draft
Owners: emnify-msk-cross-region

## 1. Overview and goals

This project delivers a cross-Region Amazon MSK (Managed Streaming for Apache Kafka) deployment in an active/passive disaster-recovery (DR) topology. One AWS Region is the active (primary) Region serving producers and consumers; the other is a warm standby (secondary) kept continuously in sync using Amazon MSK Replicator. The design includes a script-driven failover to promote the standby and a script-driven failback to return to the original primary once it recovers.

Goals:
- Continuous asynchronous replication of topic data, consumer group offsets, topic configurations, and ACLs from primary to standby.
- Low RPO with an explicit, accepted tolerance for duplicate message processing at cutover.
- Repeatable, low-effort failover and failback operated by scripts, with humans responsible only for starting and stopping applications.
- Client redirection between Regions without redeploying application artifacts.
- Cross-Region private network connectivity from applications to the MSK clusters.

Non-goals:
- Exactly-once/transactional guarantees across Regions (see Section 11).
- Zero-RPO synchronous replication (MSK Replicator is asynchronous).
- Multi-active (active/active) write topology.

## 2. Requirements and non-requirements

Functional requirements:
- FR1: Replicate all in-scope topics from primary to standby with identical topic names.
- FR2: Replicate consumer group offsets so consumers resume near their last position after a switch, using the same consumer group IDs in both Regions.
- FR3: Provide a single source of truth for the active bootstrap brokers that can be flipped without redeploying applications.
- FR4: Provide phased, idempotent failover and failback scripts for all AWS-side actions.
- FR5: Establish cross-Region private connectivity from application hosts to both clusters.

Non-functional requirements:
- NFR1: Low RPO; at-least-once delivery; duplicates tolerated at cutover.
- NFR2: Authentication via IAM and SASL/SCRAM, both over TLS.
- NFR3: Standby cluster sized with read/write capacity identical to primary.
- NFR4: Replication must not starve the source cluster (throughput controls).

Explicit acceptance:
- An unplanned failover may lose a small tail of un-replicated messages, because MSK Replicator replicates asynchronously. This is accepted under NFR1.

## 3. Architecture

Two Regions, one AWS account (required for MSK-to-MSK replication). Primary Region A runs the active cluster and active applications; secondary Region B runs the standby cluster. MSK Replicator R1 continuously copies from A to B. Applications resolve the active bootstrap string from an SSM parameter and reach whichever cluster is active over cross-Region VPC peering.

Data flow: producers and consumers in Region A talk to MSK Cluster A. MSK Replicator R1 copies data, consumer offsets, topic configurations, and ACLs from A to B using identity topic names. An SSM parameter (/kafka/active/bootstrap) holds the active bootstrap string that clients read at startup. Cross-Region VPC peering gives clients private reachability to either cluster.

Failover promotes B: applications are pointed at B (SSM flip plus restart), consumers resume from replicated offsets. Failback creates a reverse replicator R2 (B to A), drains it, returns applications to A, and restores R1.

## 4. Design decisions and rationale

### 4.1 MSK Replicator over self-managed MirrorMaker 2
Decision: Use Amazon MSK Replicator.
Rationale: Fully managed; auto-provisions and scales replication resources; sets up cross-Region networking for replication; replicates data, consumer group offsets, topic configurations, and ACLs without operating a Kafka Connect/MM2 cluster. Reference: [1].

### 4.2 Identity (same-name) topic replication
Decision: Configure the replicator with identical topic names (API TopicNameConfiguration.Type = IDENTICAL; console "Keep the same topics name").
Rationale: AWS recommends identity topic names for active/passive because failover then requires no bootstrap-string or topic-name reconfiguration. Consumers use the same consumer group IDs across Regions to resume near where they left off. References: [2][3].

### 4.3 Client redirection via SSM Parameter Store (not DNS)
Decision: Store the active cluster bootstrap string in an SSM parameter; clients read it at startup. Do not use per-broker DNS CNAMEs.
Rationale: The clusters use IAM (port 9098) and SASL/SCRAM (port 9096), both over TLS. MSK broker certificates are issued for the real broker DNS names, and Kafka clients verify the connected hostname against the certificate by default (ssl.endpoint.identification.algorithm=https). A custom CNAME such as broker1.kafka.internal would fail TLS hostname verification unless verification is disabled, which is an unacceptable security downgrade. Additionally, Kafka clients use bootstrap.servers only for the initial connection and then reconnect to the advertised broker DNS names returned in cluster metadata, so a custom domain only governs bootstrap. SSM keeps clients connecting with the real broker names (TLS and auth intact) and makes failover a parameter change plus an application restart, with no redeploy. Reference (ports): [4].

Because application start/stop is a manual step at failover (see 4.6), reading the SSM parameter at startup is sufficient; a restart picks up the new value. Optional refresh on reconnect can remove even the restart.

### 4.4 Cross-Region connectivity via VPC peering (primary), PrivateLink as alternative
Decision: Use cross-Region VPC peering between the application VPC(s) and each cluster VPC. Document the AWS PrivateLink multiple-NLB pattern as the next alternative.
Rationale: Peering is the simplest, lowest-latency, lowest-cost option for a small number of VPCs. MSK broker DNS names resolve publicly to private IPs, so peering needs only routes, security groups, and non-overlapping CIDRs; no private hosted zone is required.
Constraint: peering cannot be used with overlapping IPv4 or IPv6 CIDR blocks. If CIDRs overlap or the VPC count grows large, switch to PrivateLink.
Alternative (documented for future use): AWS PrivateLink multiple-NLB pattern. It allows overlapping CIDRs and supports cross-Region connectivity (cross-Region PrivateLink since November 2024). The multiple-NLB variant avoids changing advertised listeners (unlike single-NLB) and requires a Route 53 private hosted zone named kafka.<cluster-region>.amazonaws.com with alias records so TLS hostname verification still works. Tradeoffs: per-broker NLB and interface-endpoint cost, inter-Region data transfer, IPv4-only endpoints.
Note: MSK managed multi-VPC private connectivity (PrivateLink) is single-Region only and cannot be used across Regions. References: [5][6][7].

### 4.5 Offset sync mode: LEGACY with one active replicator at a time
Decision: Enable SynchroniseConsumerGroupOffsets=true with ConsumerGroupOffsetSyncMode=LEGACY, running exactly one replicator direction at a time (R1 in steady state; R2 only during failback).
Rationale: LEGACY synchronizes offsets based on producers writing to the source cluster, which fits strict active/passive where producers write to one Region at a time. ENHANCED mode synchronizes offsets regardless of producer location but requires a corresponding reverse-direction replicator running continuously; that is only needed for bidirectional or multi-active designs and would introduce loop considerations we avoid by construction. Reference: [8].

### 4.6 Human-initiated switching; scripted AWS actions
Decision: Failover and failback are executed by phased, idempotent scripts that perform all AWS-side actions. Starting and stopping applications remains a manual operator step because applications are numerous and deployed across heterogeneous platforms.
Rationale: A human initiating the switch prevents split-brain (no automatic DNS failover). Scripting the AWS actions makes them fast, deterministic, and repeatable. Phased sub-commands (for example pre, cutover, post) let the operator perform manual application steps between phases; each phase is idempotent, logs its actions, and validates state.

## 5. Failover and failback flows (verified against AWS runbooks)

### 5.1 Unplanned failover (identity topic names)
1. Attempt to stop producers and consumers on the primary cluster (may not succeed during a Region impairment).
2. Start producers and consumers on the secondary cluster. Because Replicator already replicated metadata including read ACLs and consumer group offsets, they resume from near where they left off.

Note: an unplanned failover can result in some data loss due to asynchronous replication. Reference: [9]. Mapped to this project: the failover script updates the SSM bootstrap parameter to Region B between the operator stop (step 1) and start (step 2) actions.

### 5.2 Failback (identity topic names)
1. Create a new replicator with the secondary cluster as source and primary as target, starting position EARLIEST, identical topic names. This copies back all data written to the secondary after failover.
2. Monitor the MessageLag metric on the new replicator until it reaches 0.
3. Stop producers on the secondary; start producers on the primary.
4. Wait for consumers MaxOffsetLag on the secondary to reach 0 (all data processed).
5. Stop consumers on the secondary; start consumers on the primary.
6. Delete the failback replicator (secondary to primary).
7. Verify the original primary-to-secondary replicator is RUNNING with ReplicatorThroughput greater than 0.

Reference: [10]. Loop prevention: with identity topic names, MSK Replicator automatically filters messages that already originated from the source, which makes the EARLIEST-start failback safe. You still incur data processing and transfer charges for scanning the secondary topics; track ReplicatorBytesInPerSec.

## 6. Schema registry cross-Region strategy (major concern)

MSK Replicator does not replicate a schema registry. If producers and consumers use schemas, the standby Region must be able to resolve the same schema IDs, or consumers fail to deserialize after failover.

Strategy:
- Ensure schema definitions and IDs are available and identical in both Regions.
- For Glue Schema Registry (Region-scoped), establish a controlled sync of registries and schema versions between Regions so schema IDs align.
- For a Confluent-style registry, replicate the _schemas topic or run a registry in the standby that reads the replicated data.
- Validate end to end: produce schema-encoded data in A, fail over, and confirm a consumer in B resolves the schema and deserializes correctly.

This is tracked as the first task of the Production Hardening phase.

## 7. Security

- Authentication: IAM (9098) and SASL/SCRAM (9096), both over TLS. Encryption in transit enabled.
- Secrets and keys are Region-scoped. Broker volumes are encrypted at rest with the AWS-managed key (aws/kafka) as-built; a CMK for at-rest is an option requiring cluster replacement (see docs/encryption.md). SASL/SCRAM secrets (AmazonMSK_ prefix) exist independently in each Region (identical values, not replicated), each with a Region-local CMK; rotate in both Regions or use Secrets Manager cross-Region replication.
- Replicator authorization: a dedicated service execution role (SER) with least-privilege permissions for topic, topic-config, ACL, and consumer-offset replication.
- ACLs and topic configurations are replicated automatically when enabled; cluster-level settings and client permissions must be pre-configured on the target.
- Client access is private only (VPC peering); broker security groups allow 9096/9098 from the peer CIDR ranges. References: [2][4].

## 8. Monitoring, SLOs, and alarms

Key metrics: MessageLag and replication latency (replication progress), MaxOffsetLag (consumer processing during failback), ReplicatorThroughput, ReplicatorBytesInPerSec, plus cluster health (ActiveControllerCount, UnderReplicatedPartitions, OfflinePartitionsCount, disk and CPU).

SLOs (to be finalized in hardening):
- Define target RPO and RTO with numeric values.
- Alarm thresholds on replication lag and replicator failures, wired to paging.
- A documented data-loss budget for unplanned failover.

## 9. Capacity and cost considerations

- Standby must have read/write capacity identical to primary so it can absorb full load on failover. Reference: [2].
- Size the replicator and apply Kafka quotas so replication does not starve the source. Reference: [11].
- Cost drivers: two full clusters, cross-Region replication data processing and transfer, and the failback EARLIEST-scan (tracked via ReplicatorBytesInPerSec). With PrivateLink (alternative), add per-broker NLB and interface-endpoint costs.

## 10. Risks and limitations

- Async replication implies non-zero RPO; unplanned failover can lose a small tail of data.
- Schema registry replication is out of MSK Replicator scope and must be handled separately (Section 6).
- VPC peering requires non-overlapping CIDRs and is best for a small number of VPCs.
- Offset sync produces near, not exact, resume points; expect bounded reprocessing (duplicates).

## 11. Future considerations

- Exactly-once / at-least-once: this design targets at-least-once with duplicate tolerance. Exactly-once and transactional/EOS semantics are not preserved across replication. If a future workload requires them, revisit consumer design, transactional producers, and possibly ENHANCED bidirectional offset sync.
- Active/active (multi-active) topology, if lower cross-Region latency for local writes is needed, using ENHANCED offset sync and bidirectional replicators with cycle detection.
- Automating the failover decision (health-based) while preserving split-brain safeguards.

## 12. References

- [1] Amazon MSK Replicator overview | https://docs.aws.amazon.com/msk/latest/developerguide/msk-replicator.html
- [2] Active-passive replication | https://docs.aws.amazon.com/msk/latest/developerguide/msk-replicator-active-passive.html
- [3] CreateReplicator API (TopicNameConfiguration IDENTICAL vs PREFIXED_WITH_SOURCE_CLUSTER_ALIAS) | https://boto3.amazonaws.com/v1/documentation/api/latest/reference/services/kafka/client/create_replicator.html
- [4] Port information for Amazon MSK | https://docs.aws.amazon.com/msk/latest/developerguide/port-info.html
- [5] Secure connectivity patterns to access Amazon MSK across AWS Regions | https://aws.amazon.com/blogs/big-data/secure-connectivity-patterns-to-access-amazon-msk-across-aws-regions/
- [6] Access from within AWS outside the cluster VPC | https://docs.aws.amazon.com/msk/latest/developerguide/aws-access.html
- [7] Multi-VPC private connectivity (single-Region only) | https://docs.aws.amazon.com/msk/latest/developerguide/aws-access-mult-vpc.html
- [8] CreateReplicator API (SynchroniseConsumerGroupOffsets, ConsumerGroupOffsetSyncMode LEGACY/ENHANCED) | https://boto3.amazonaws.com/v1/documentation/api/latest/reference/services/kafka/client/create_replicator.html
- [9] Unplanned failover | https://docs.aws.amazon.com/msk/latest/developerguide/msk-replicator-unplanned-failover.html
- [10] Failback | https://docs.aws.amazon.com/msk/latest/developerguide/msk-replicator-failback.html
- [11] Managing replication throughput with Kafka quotas | https://docs.aws.amazon.com/msk/latest/developerguide/msk-replicator-bp-quotas.html

## Architecture diagram

```mermaid
flowchart LR
  subgraph A[Region eu-central-1 PRIMARY]
    PA[Producers / Consumers] --> CA[(MSK emnify-msk-primary)]
    TC[Test client EC2]
  end
  subgraph B[Region eu-west-1 STANDBY]
    CB[(MSK emnify-msk-secondary)]
  end
  CA -- "Replicator a-to-b: data + offsets + configs/ACLs, IDENTICAL names" --> CB
  CB -. "Replicator b-to-a: failback only (transient)" .-> CA
  SSM[/SSM /kafka/active/bootstrap/] -. read at startup .-> PA
  A === |cross-Region VPC peering| B
```

## Measured behavior (from the DR game day)

These are observed values from this deployment, not guarantees; treat as indicative and re-measure under real load.

- Consumer offset synchronization: committed offsets were visible on the other cluster within roughly 90 seconds; a shared-group consumer resumed from synced offsets (non-zero start) and did not reprocess already-consumed messages.
- New-topic replication (detection) latency: a newly created topic took on the order of a minute or two to be detected and start replicating (StartingPosition LATEST means pre-detection messages are not copied).
- Planned failback data completeness: all 10 messages produced to the standby during failover were replicated back to the primary by the reverse replicator (no data loss on planned failback).
- Unplanned failover RPO: non-zero and bounded by replication lag; a small tail of un-replicated messages can be lost (asynchronous replication).
- RTO: operator-driven; dominated by application stop/start plus the SSM parameter flip (seconds for the flip). Failback additionally requires the reverse replicator to reach RUNNING and drain (about 30 minutes to create).

RPO/RTO targets remain to be formally agreed; see docs/improvements.md (SLOs).

---
Doc metadata: owner emnify-msk-cross-region; last updated 2026-08-22. Change history in CHANGELOG.md.
