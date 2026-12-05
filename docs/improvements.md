# Implementation improvements (backlog - NOT implemented)

Last updated: 2026-08-22. These are recommendations only; none are applied. Priority: H=high, M=medium, L=low.

## Reliability and correctness
- [H] Encryption at rest with a CMK. Broker volumes currently use the AWS-managed key. Move to per-Region CMKs for key control/compliance (requires cluster replacement). See docs/encryption.md.
- [H] Schema registry cross-Region availability. MSK Replicator does not replicate a schema registry; if schemas are used, ensure schema ids resolve in the standby (Glue Schema Registry sync, or replicate the _schemas topic for Confluent-style registries).
- [M] Topic seeding for full replication. Because the forward replicator uses LATEST, pre-create critical topics on both clusters or run an initial EARLIEST seed so no pre-detection data is lost.
- [M] Consumer idempotency. The design is at-least-once with duplicate tolerance; verify consumers are idempotent and document ordering / exactly-once limitations.

## Security
- [H] Least-privilege IAM. Scope the test-client role (currently kafka-cluster:* wildcards) and consider a scoped policy for the replicator SER instead of the broad AWS managed policy.
- [M] Tighten broker security groups. Ingress currently allows the whole peer /16 on Kafka ports; scope to actual application subnets.
- [M] KMS key policies. Apply least-privilege key policies to the SCRAM CMKs (and any at-rest CMK).
- [L] Private test client. Replace the public-subnet test EC2 with a private subnet + NAT or VPC endpoints; terminate when idle.

## Observability
- [H] Expand alarms. Add disk usage (KafkaDataLogsDiskUsed), CPU (CpuUser+CpuSystem), ReplicationLatency, and consumer lag alarms; build CloudWatch dashboards per Region.
- [M] SLOs. Replace the placeholder MessageLag>50000 threshold with values derived from an agreed RPO/RTO and a documented data-loss budget for unplanned failover.

## Operations and cost
- [H] Full IaC + remote state. The terraform/ project mirrors the stack but needs review, a remote backend (S3+DynamoDB), and drift detection before it is the source of truth.
- [M] Failover automation. Wrap the phased scripts in SSM Documents or Step Functions with manual approval gates and health-based decision input.
- [M] Cost controls. Six m7g.large brokers plus storage, a replicator, and a test EC2 run continuously. Consider MSK Serverless or smaller brokers for non-prod, and stop/terminate the test client when idle. Add a cost model.
- [M] Secret rotation. Add rotation for the SCRAM secrets (apply in both Regions, or switch to Secrets Manager cross-Region replication).
- [L] Kafka quotas. Apply client/replication quotas to protect the source cluster during heavy replication, and load-test the standby at peak.

## Testing
- [M] Recurring DR drills with automated post-cutover validation, beyond the one-off game day performed.
- [L] Production client library. Evaluate confluent-kafka (librdkafka) for first-class MSK IAM support instead of kafka-python.

## Design references (new)
- [H] Automated failover with health-check detection: design in docs/automated-failover.md (functional canary + composite alarm + Step Functions with manual-approval gate + client-refresh/restart; Route 53 ARC option). Not implemented.
- [H] Schema registry cross-Region strategy: design in docs/schema-registry.md (central-registry tradeoffs vs per-Region replicated registries; recommend standby self-sufficiency). Not implemented.
