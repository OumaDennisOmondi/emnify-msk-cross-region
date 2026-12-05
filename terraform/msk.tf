# ---------------- MSK clusters ----------------
# Encryption at rest (as-built): encryption_info.encryption_at_rest_kms_key_arn is OMITTED,
# so MSK uses the AWS-managed key (aws/kafka). To use a CMK, set var.at_rest_kms_key_arn_* and
# uncomment the encryption_at_rest_kms_key_arn lines below (requires cluster recreate).

resource "aws_msk_cluster" "primary" {
  cluster_name           = "emnify-msk-primary"
  kafka_version          = var.kafka_version
  number_of_broker_nodes = var.broker_count

  broker_node_group_info {
    instance_type   = var.broker_instance_type
    client_subnets  = aws_subnet.primary[*].id
    security_groups = [aws_security_group.primary_broker.id]
    storage_info {
      ebs_storage_info { volume_size = var.broker_ebs_gib }
    }
    connectivity_info {
      vpc_connectivity {
        client_authentication {
          sasl { iam = true }
        }
      }
    }
  }

  client_authentication {
    sasl {
      iam   = true
      scram = true
    }
  }

  encryption_info {
    encryption_in_transit {
      client_broker = "TLS"
      in_cluster    = true
    }
    # encryption_at_rest_kms_key_arn = var.at_rest_kms_key_arn_primary  # CMK option (see docs)
  }

  enhanced_monitoring = "PER_BROKER"
  tags                = merge(var.tags, { Role = "primary" })
}

resource "aws_msk_cluster" "secondary" {
  provider               = aws.secondary
  cluster_name           = "emnify-msk-secondary"
  kafka_version          = var.kafka_version
  number_of_broker_nodes = var.broker_count

  broker_node_group_info {
    instance_type   = var.broker_instance_type
    client_subnets  = aws_subnet.secondary[*].id
    security_groups = [aws_security_group.secondary_broker.id]
    storage_info {
      ebs_storage_info { volume_size = var.broker_ebs_gib }
    }
    connectivity_info {
      vpc_connectivity {
        client_authentication {
          sasl { iam = true }
        }
      }
    }
  }

  client_authentication {
    sasl {
      iam   = true
      scram = true
    }
  }

  encryption_info {
    encryption_in_transit {
      client_broker = "TLS"
      in_cluster    = true
    }
    # encryption_at_rest_kms_key_arn = var.at_rest_kms_key_arn_secondary  # CMK option (see docs)
  }

  enhanced_monitoring = "PER_BROKER"
  tags                = merge(var.tags, { Role = "secondary" })
}

# ---------------- SASL/SCRAM secret association ----------------
resource "aws_msk_scram_secret_association" "primary" {
  cluster_arn     = aws_msk_cluster.primary.arn
  secret_arn_list = [aws_secretsmanager_secret.scram_primary.arn]
  depends_on      = [aws_secretsmanager_secret_version.scram_primary]
}

resource "aws_msk_scram_secret_association" "secondary" {
  provider        = aws.secondary
  cluster_arn     = aws_msk_cluster.secondary.arn
  secret_arn_list = [aws_secretsmanager_secret.scram_secondary.arn]
  depends_on      = [aws_secretsmanager_secret_version.scram_secondary]
}

# ---------------- Cluster resource policies (required for cross-Region replication) ----------------
# Both clusters get the policy so either can act as a replication SOURCE (forward and failback).
resource "aws_msk_cluster_policy" "primary" {
  cluster_arn = aws_msk_cluster.primary.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = ["kafka.amazonaws.com"] }
      Action    = ["kafka:CreateVpcConnection", "kafka:GetBootstrapBrokers", "kafka:DescribeClusterV2"]
      Resource  = aws_msk_cluster.primary.arn
    }]
  })
}

resource "aws_msk_cluster_policy" "secondary" {
  provider    = aws.secondary
  cluster_arn = aws_msk_cluster.secondary.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = ["kafka.amazonaws.com"] }
      Action    = ["kafka:CreateVpcConnection", "kafka:GetBootstrapBrokers", "kafka:DescribeClusterV2"]
      Resource  = aws_msk_cluster.secondary.arn
    }]
  })
}
