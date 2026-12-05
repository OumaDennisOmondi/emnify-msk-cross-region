# Terraform (as-built codification) - NOT applied

This Terraform mirrors the resources that were built imperatively for the cross-Region MSK active/passive DR stack. It has NOT been run (no init/plan/apply) and MUST be reviewed and validated before use. Treat it as a faithful starting point, not a turnkey artifact.

## Layout
- providers.tf: aws (primary) + aws.secondary alias + random provider.
- variables.tf: regions, CIDRs, AZs, Kafka version, broker type/count, SCRAM, at-rest KMS options, alarm email.
- network.tf: VPCs, subnets, broker SGs, cross-Region peering + routes.
- kms_secrets.tf: per-Region CMKs + independent SASL/SCRAM secrets (identical values).
- msk.tf: both clusters, SCRAM associations, cluster resource policies, multi-VPC IAM connectivity.
- iam.tf: replicator SER + test-client role/profile/policies.
- replicator.tf: forward replicator (primary to secondary).
- ssm.tf: /kafka/active/bootstrap in both Regions (value ignored after create).
- monitoring.tf: SNS topics + email subscriptions + CloudWatch alarms.
- testclient.tf: test EC2 (public subnet + IGW + egress SG).
- outputs.tf, terraform.tfvars.example.

## Usage (when you are ready)
1. Review every file. 2. terraform init. 3. terraform plan. 4. terraform apply.
Use -target for phased applies if desired (network, then clusters, then replicator).

## MUST VERIFY before apply (provider-version specific)
- aws_msk_replicator: confirm argument names against your aws provider version. In particular vpc_config.security_groups_ids (odd pluralization), and whether a consumer_group_offset_sync_mode argument is exposed (LEGACY is the default here). Cross-Region replicator resources are relatively new.
- Multi-VPC IAM connectivity: represented via broker_node_group_info.connectivity_info.vpc_connectivity. Enabling it on an existing cluster is an update; on create it must be compatible with your settings. Unauthenticated auth is not allowed with multi-VPC.
- SCRAM: aws_msk_scram_secret_association requires the secret encrypted with a CMK (as coded) and the AmazonMSK_ name prefix.
- Cluster create ordering: the replicator depends on cluster policies and the SER; keep the depends_on blocks.

## Known gaps vs as-built
- Encryption at rest: coded to use the AWS-managed key (encryption_at_rest_kms_key_arn omitted), matching what was deployed. To use a CMK, set var.at_rest_kms_key_arn_* and uncomment the lines in msk.tf (this forces cluster replacement).
- Test client user_data does NOT embed producer.py/consumer.py; copy them from scripts/testclient/ (or bake an AMI). The imperative build injected them via user_data; kept out here to avoid drift with the repo copies.
- Reverse replicator (failback) is intentionally not managed here; it is transient and created by scripts/failback.sh.
- Region opt-in: eu-west-1 is enabled by default. If you switch to an opt-in Region, enable it on the account first.

## State
No remote backend is configured. Add an S3 + DynamoDB backend before real use so state is shared and locked.
