# ---------------- Forward MSK Replicator (primary -> secondary) ----------------
# Created in the TARGET Region (eu-west-1). Source needs a VpcConfig with subnets (no SG);
# target needs subnets + SG. Identity topic names, offset sync LEGACY.
resource "aws_msk_replicator" "forward" {
  provider                   = aws.secondary
  replicator_name            = "emnify-msk-repl-a-to-b"
  service_execution_role_arn = aws_iam_role.replicator_ser.arn

  kafka_cluster {
    amazon_msk_cluster {
      msk_cluster_arn = aws_msk_cluster.primary.arn
    }
    vpc_config {
      subnet_ids = aws_subnet.primary[*].id
    }
  }

  kafka_cluster {
    amazon_msk_cluster {
      msk_cluster_arn = aws_msk_cluster.secondary.arn
    }
    vpc_config {
      subnet_ids         = aws_subnet.secondary[*].id
      security_groups_ids = [aws_security_group.secondary_broker.id]
    }
  }

  replication_info_list {
    source_kafka_cluster_arn = aws_msk_cluster.primary.arn
    target_kafka_cluster_arn = aws_msk_cluster.secondary.arn
    target_compression_type  = "NONE"

    topic_replication {
      topics_to_replicate                     = [".*"]
      copy_topic_configurations               = true
      copy_access_control_lists_for_topics    = true
      detect_and_copy_new_topics              = true
      starting_position { type = "LATEST" }
      topic_name_configuration { type = "IDENTICAL" }
    }

    consumer_group_replication {
      consumer_groups_to_replicate        = [".*"]
      detect_and_copy_new_consumer_groups = true
      synchronise_consumer_group_offsets  = true
    }
  }

  tags = var.tags
  depends_on = [
    aws_msk_cluster_policy.primary,
    aws_iam_role_policy_attachment.replicator_ser_managed
  ]
}

# NOTE: the reverse replicator (emnify-msk-repl-b-to-a) is created only during failback
# by scripts/failback.sh and is intentionally NOT managed here (transient resource).
