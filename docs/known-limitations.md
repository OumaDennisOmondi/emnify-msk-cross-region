# Known limitations and gotchas

Last updated: 2026-08-22.

1. kafka-python version. The IAM OAUTHBEARER token provider (aws-msk-iam-sasl-signer-python) works with kafka-python 2.0.2. The newer 3.x line broke the provider integration in testing (bootstrap timeouts). Pin kafka-python==2.0.2, or use confluent-kafka for production clients.

2. Replicator StartingPosition = LATEST. The forward replicator only copies messages produced AFTER it detects a topic. New topics are detected on an interval (order of minutes), so messages written before detection are not replicated. Observed in testing: the first batch produced to a brand-new topic did not reach the standby. For topics that must be fully seeded, pre-create them on both clusters or run an initial EARLIEST seed.

3. Consumer offset sync requires the same group id. Offset synchronization only helps if consumers use the SAME group id in both Regions. Throwaway groups with auto_offset_reset=earliest will reprocess the whole topic. Offset sync is periodic, so expect a small reprocessing/duplicate window at cutover (at-least-once).

4. Encryption at rest uses the AWS-managed key. Broker volumes use aws/kafka (not a CMK). Switching to a CMK requires cluster replacement. See docs/encryption.md.

5. SASL/SCRAM secrets are independent per Region (not replicated). Rotate credentials in both Regions. Optionally switch to Secrets Manager cross-Region replication.

6. SASL/SCRAM and ACLs. This project relies on the default allow.everyone.if.no.acl.found=true for the SCRAM path. If you turn on multi-VPC private connectivity for SCRAM (not done here; only IAM multi-VPC is enabled) you must set Kafka ACLs and allow.everyone.if.no.acl.found=false.

7. Opt-in Regions. eu-central-2 (Zurich) was DISABLED on the account, which is why eu-west-1 was chosen as the secondary. Opt-in Regions must be enabled on the account before use, and MSK Replicator Region support should be confirmed.

8. Cross-Region replicator placement. The replicator is created in the TARGET Region. The source cluster needs multi-VPC IAM connectivity ON plus a resource-based policy. Both clusters here are pre-staged for bidirectional readiness (so failback is fast), which is a standing PrivateLink surface.

9. Failover is human-initiated. RTO depends on an operator running the phased scripts and starting/stopping applications. There is no automated health-based failover (intentional, to avoid split-brain).

10. Test client has a public IP. The test EC2 sits in a public subnet with an egress-only security group (no inbound; access via SSM Session Manager). For stricter setups use a private subnet with a NAT gateway or VPC endpoints.

11. Reverse replicator is transient. emnify-msk-repl-b-to-a exists only during failback and is deleted on restore. Terraform does not manage it.
