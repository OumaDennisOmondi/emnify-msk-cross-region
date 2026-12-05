# Changelog

All notable changes to the emnify-msk-cross-region project.

## 2026-08-22
- Docs: added terraform/ codification of the as-built stack (not applied).
- Docs: added docs/encryption.md (at-rest AWS-managed key as-built; CMK option) and corrected design.md wording.
- Docs: added docs/known-limitations.md and docs/improvements.md (implementation backlog, not implemented).
- Docs: added mermaid architecture diagram and measured RPO/RTO to design.md.
- Docs: strengthened failover/failback playbooks with decision criteria and abort/rollback branches.
- Ops: externalized resource ids to resources.env; refactored scripts/teardown.sh to source it.
- Monitoring: confirmed SNS email subscription (<OPERATOR_EMAIL>) in both Regions.
- Test client: synced /opt/testclient scripts to repo (consumer --offset added).

## Phase 1 build (earlier)
- Provisioned VPCs, subnets, security groups, cross-Region VPC peering.
- Provisioned MSK primary (eu-central-1) and standby (eu-west-1): Kafka 3.9.x.kraft, 3x kafka.m7g.large, IAM + SASL/SCRAM, TLS.
- Created forward MSK Replicator (identity names, offset sync LEGACY, copy configs/ACLs).
- Created SASL/SCRAM CMKs + secrets and associated them; SSM /kafka/active/bootstrap; SNS + CloudWatch alarms.
- Provisioned SSM-managed test client; validated IAM + SCRAM produce/consume and cross-Region replication; ran a full failover + failback DR game day.
- Authored design, setup instructions, README, plan, playbooks, resource inventory, and teardown script.
- Docs: added docs/automated-failover.md and docs/schema-registry.md (design proposals, not implemented); linked from docs/improvements.md.
- Docs: consolidated addenda inline (design.md Section 7 at-rest + secrets wording corrected; setup Section 4 step 3 corrected) and removed the duplicate README Repository layout in favor of a single Documentation index.
