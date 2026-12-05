# Project Plan: Cross-Region MSK Active/Passive DR

Status: Phase 1 complete. Phase 2 optional (not implemented). Phase 3 (docs) complete.

## Goal

Active/passive cross-Region MSK DR: active primary in eu-central-1 replicating to a warm standby in eu-west-1 via MSK Replicator, with scripted failover and failback, SSM-based client redirection, low RPO, and tolerated duplicates at cutover.

## Key decisions (see docs/design.md for rationale)

- MSK Replicator over self-managed MirrorMaker 2.
- Identity (same-name) topic replication; same consumer group ids across Regions.
- Client redirection via SSM parameter (not DNS), because IAM/SCRAM run over TLS and MSK broker certs would fail hostname verification behind custom DNS.
- Cross-Region VPC peering (non-overlapping CIDRs); PrivateLink multi-NLB documented as the alternative.
- LEGACY offset sync with one active replicator direction at a time (reverse created only for failback).
- Human-initiated switching; scripts perform AWS actions, operators start/stop applications.

## Phase 1: Core implementation (COMPLETE)

1. VPCs + subnets in both Regions (DNS enabled, non-overlapping CIDRs). DONE
2. Broker security groups (9094/9096/9098 + self-reference). DONE
3. Primary MSK cluster (eu-central-1, m7g.large x3, 3.9.x.kraft, IAM + SASL/SCRAM, TLS). DONE
4. Standby MSK cluster (eu-west-1, matched capacity). DONE
5. Forward MSK Replicator A to B (identity names, offset sync LEGACY, copy configs/ACLs). DONE
6. SSM /kafka/active/bootstrap in both Regions. DONE
7. Cross-Region VPC peering + routes. DONE
8. SASL/SCRAM: CMK per Region + AmazonMSK_ secret + association. DONE
9. Failover and failback scripts (scripts/). DONE
10. Monitoring: SNS topics + CloudWatch alarms both Regions. DONE
11. Test client EC2 (SSM-managed) with producer.py/consumer.py. DONE
12. End-to-end validation (IAM + SCRAM), replication, offset-sync resume. DONE
13. DR game day: failover + failback exercised, no data loss on planned failback. DONE

## Phase 2: Production hardening (OPTIONAL, not implemented)

These items would take the deployment from architecturally-correct to fully production-hardened. They are optional and can be scheduled later.

1. Schema registry cross-Region availability (major concern): MSK Replicator does not replicate a schema registry. Ensure schema ids resolve identically in both Regions (Glue Schema Registry sync, or replicate the _schemas topic for a Confluent-style registry).
2. Regional secrets and KMS parity via Secrets Manager cross-Region replication; IAM auth policies in both Regions.
3. Capacity parity, replicator sizing, and Kafka quotas; peak load testing on the standby.
4. IaC (CloudFormation/CDK/Terraform) and drift detection to keep both Regions identical.
5. SLOs and alarms: define RPO/RTO targets, subscribe a paging/email endpoint to the SNS topics (currently no subscribers), and a data-loss budget for unplanned failover.
6. Consumer idempotency review (at-least-once with duplicates); document ordering and exactly-once limitations.
7. Recurring DR drills with automated post-cutover validation and an on-call runbook.
8. Cost model (dual clusters + cross-Region replication + failback earliest-scan).

## Phase 3: Documentation (COMPLETE)

- docs/design.md: design decisions and rationale.
- docs/setup-instructions.md: end-to-end provisioning.
- README.md: resource access + build flow.
- docs/failover-playbook.md, docs/failback-playbook.md: DR runbooks.
- docs/resource-ids.md: resource inventory and action log.

## Known follow-ups / notes

- SNS alarm topics have no subscribers yet (Phase 2 item 5).
- Client library: pin kafka-python==2.0.2 (3.x broke OAUTHBEARER for IAM).
- Forward replicator uses StartingPosition LATEST, so only messages produced after a topic is detected are replicated.
- Resources are retained for review; nothing is scheduled for deletion.

## Update
- Phase 2 item 5 (partial): SNS alarm email subscription (<OPERATOR_EMAIL>) is now subscribed AND confirmed in both Regions; alarms deliver email. Remaining Phase 2 items still optional.
- Verified test client <TESTCLIENT_INSTANCE_ID> has producer.py/consumer.py + deps (kafka-python 2.0.2, aws-msk-iam-sasl-signer-python, boto3), synced with scripts/testclient/.

---
Doc metadata: owner emnify-msk-cross-region; last updated 2026-08-22. Change history in CHANGELOG.md.

## Doc index
See README.md Documentation index for the full list. New design docs: docs/automated-failover.md, docs/schema-registry.md (both optional, not implemented).
