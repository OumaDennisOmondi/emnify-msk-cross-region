# Encryption (as-built and options)

Last updated: 2026-08-22. Owner: emnify-msk-cross-region.

## Encryption in transit (implemented)
- Client-to-broker: TLS (client_broker = TLS). Plaintext (9092) is disabled; clients use TLS ports 9094 (TLS), 9096 (SASL/SCRAM), 9098 (IAM).
- In-cluster (broker-to-broker): enabled.

## Encryption at rest (implemented: AWS-managed key)
- The MSK broker storage volumes are encrypted at rest using the AWS-managed KMS key (aws/kafka). At cluster creation, no encryption_at_rest_kms_key_arn / DataVolumeKMSKeyId was set, so MSK defaults to the AWS-managed key.
- This is a correction to earlier wording in design.md Section 7, which implied a customer-managed key (CMK) per Region for at-rest. As-built, the CMKs created in this project are used ONLY to encrypt the SASL/SCRAM secrets in Secrets Manager, not the broker volumes.

## Encryption at rest (option: customer-managed key / CMK)
- You can instead encrypt broker volumes with a CMK per Region. Considerations:
  - The at-rest key is set at cluster creation and cannot be changed in place; switching to a CMK requires creating a new cluster (replace).
  - The CMK key policy must allow the MSK service to use the key.
  - In Terraform: set var.at_rest_kms_key_arn_primary / _secondary and uncomment encryption_at_rest_kms_key_arn in terraform/msk.tf (this forces cluster replacement).
  - Benefits: customer control over key lifecycle, rotation, and access auditing; often required by compliance.

## SASL/SCRAM secret encryption (implemented: CMK)
- The AmazonMSK_ SCRAM secrets are encrypted with a customer-managed KMS key per Region (alias/emnify-msk-scram). MSK requires SCRAM secrets to use a CMK (not the default Secrets Manager key). See docs/design.md addendum on secret placement.

## Summary
- In transit: TLS everywhere (implemented).
- At rest, broker volumes: AWS-managed key (implemented); CMK is an option requiring cluster replacement.
- At rest, SCRAM secrets: customer-managed CMK (implemented, required by MSK).
