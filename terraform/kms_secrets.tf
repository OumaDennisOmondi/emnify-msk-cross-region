# Customer-managed KMS keys used to encrypt the SASL/SCRAM secrets (required by MSK: not the default SM key).
resource "aws_kms_key" "scram_primary" {
  description = "emnify MSK SCRAM secret encryption (primary)"
  tags        = var.tags
}

resource "aws_kms_alias" "scram_primary" {
  name          = "alias/emnify-msk-scram"
  target_key_id = aws_kms_key.scram_primary.key_id
}

resource "aws_kms_key" "scram_secondary" {
  provider    = aws.secondary
  description = "emnify MSK SCRAM secret encryption (secondary)"
  tags        = var.tags
}

resource "aws_kms_alias" "scram_secondary" {
  provider      = aws.secondary
  name          = "alias/emnify-msk-scram"
  target_key_id = aws_kms_key.scram_secondary.key_id
}

# Optional generated password when scram_password is not supplied.
resource "random_password" "scram" {
  count   = var.scram_password == null ? 1 : 0
  length  = 32
  special = false
}

locals {
  scram_password = var.scram_password != null ? var.scram_password : random_password.scram[0].result
  scram_secret   = jsonencode({ username = var.scram_username, password = local.scram_password })
}

# As-built: two INDEPENDENT secrets (one per Region), identical values, each with a Region-local CMK.
# Alternative: use aws_secretsmanager_secret replica{} to replicate one primary secret (see encryption/secrets docs).
resource "aws_secretsmanager_secret" "scram_primary" {
  name       = "AmazonMSK_emnify_msk"
  kms_key_id = aws_kms_key.scram_primary.arn
  tags       = var.tags
}

resource "aws_secretsmanager_secret_version" "scram_primary" {
  secret_id     = aws_secretsmanager_secret.scram_primary.id
  secret_string = local.scram_secret
}

resource "aws_secretsmanager_secret" "scram_secondary" {
  provider   = aws.secondary
  name       = "AmazonMSK_emnify_msk"
  kms_key_id = aws_kms_key.scram_secondary.arn
  tags       = var.tags
}

resource "aws_secretsmanager_secret_version" "scram_secondary" {
  provider      = aws.secondary
  secret_id     = aws_secretsmanager_secret.scram_secondary.id
  secret_string = local.scram_secret
}
