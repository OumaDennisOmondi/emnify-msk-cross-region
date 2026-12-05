# ---------------- SSM client-redirection parameter (both Regions) ----------------
# Seeded with the primary IAM bootstrap string. Failover/failback scripts update this value.
resource "aws_ssm_parameter" "active_bootstrap_primary" {
  name  = "/kafka/active/bootstrap"
  type  = "String"
  value = aws_msk_cluster.primary.bootstrap_brokers_sasl_iam
  tags  = var.tags
  lifecycle {
    ignore_changes = [value]  # value is managed operationally by failover/failback scripts
  }
}

resource "aws_ssm_parameter" "active_bootstrap_secondary" {
  provider = aws.secondary
  name     = "/kafka/active/bootstrap"
  type     = "String"
  value    = aws_msk_cluster.primary.bootstrap_brokers_sasl_iam
  tags     = var.tags
  lifecycle {
    ignore_changes = [value]
  }
}
