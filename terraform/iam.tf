data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
}

# ---------------- MSK Replicator service execution role (SER) ----------------
resource "aws_iam_role" "replicator_ser" {
  name = "emnify-msk-replicator-ser"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "kafka.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "aws:SourceAccount" = local.account_id } }
    }]
  })
  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "replicator_ser_managed" {
  role       = aws_iam_role.replicator_ser.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSMSKReplicatorExecutionRole"
}

# ---------------- Test client role + instance profile ----------------
resource "aws_iam_role" "testclient" {
  name = "emnify-msk-testclient-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "testclient_ssm" {
  role       = aws_iam_role.testclient.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "testclient_inline" {
  name = "emnify-msk-testclient-inline"
  role = aws_iam_role.testclient.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "KafkaCluster"
        Effect = "Allow"
        Action = [
          "kafka-cluster:Connect", "kafka-cluster:DescribeCluster", "kafka-cluster:AlterCluster",
          "kafka-cluster:*Topic*", "kafka-cluster:ReadData", "kafka-cluster:WriteData",
          "kafka-cluster:WriteDataIdempotently", "kafka-cluster:*Group*"
        ]
        Resource = [
          aws_msk_cluster.primary.arn,
          "${replace(aws_msk_cluster.primary.arn, "cluster/", "topic/")}/*",
          "${replace(aws_msk_cluster.primary.arn, "cluster/", "group/")}/*",
          aws_msk_cluster.secondary.arn,
          "${replace(aws_msk_cluster.secondary.arn, "cluster/", "topic/")}/*",
          "${replace(aws_msk_cluster.secondary.arn, "cluster/", "group/")}/*"
        ]
      },
      {
        Sid      = "KafkaDescribe"
        Effect   = "Allow"
        Action   = ["kafka:GetBootstrapBrokers", "kafka:DescribeClusterV2"]
        Resource = "*"
      },
      {
        Sid      = "Secrets"
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = [aws_secretsmanager_secret.scram_primary.arn, aws_secretsmanager_secret.scram_secondary.arn]
      },
      {
        Sid      = "Kms"
        Effect   = "Allow"
        Action   = ["kms:Decrypt"]
        Resource = [aws_kms_key.scram_primary.arn, aws_kms_key.scram_secondary.arn]
      }
    ]
  })
}

resource "aws_iam_instance_profile" "testclient" {
  name = "emnify-msk-testclient-profile"
  role = aws_iam_role.testclient.name
}
