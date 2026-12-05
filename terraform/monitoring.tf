# ---------------- SNS + CloudWatch alarms (both Regions) ----------------
resource "aws_sns_topic" "alarms_primary" {
  name = "emnify-msk-alarms"
  tags = var.tags
}

resource "aws_sns_topic" "alarms_secondary" {
  provider = aws.secondary
  name     = "emnify-msk-alarms"
  tags     = var.tags
}

resource "aws_sns_topic_subscription" "email_primary" {
  topic_arn = aws_sns_topic.alarms_primary.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

resource "aws_sns_topic_subscription" "email_secondary" {
  provider  = aws.secondary
  topic_arn = aws_sns_topic.alarms_secondary.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

locals {
  cluster_health = {
    OfflinePartitions = { metric = "OfflinePartitionsCount", op = "GreaterThanOrEqualToThreshold", thr = 1, stat = "Maximum" }
    UnderReplicated   = { metric = "UnderReplicatedPartitions", op = "GreaterThanOrEqualToThreshold", thr = 1, stat = "Maximum" }
    ActiveController  = { metric = "ActiveControllerCount", op = "LessThanThreshold", thr = 1, stat = "Average" }
  }
}

resource "aws_cloudwatch_metric_alarm" "primary_health" {
  for_each            = local.cluster_health
  alarm_name          = "emnify-msk-primary-${each.key}"
  comparison_operator = each.value.op
  evaluation_periods  = 1
  period              = 300
  namespace           = "AWS/Kafka"
  metric_name         = each.value.metric
  statistic           = each.value.stat
  threshold           = each.value.thr
  dimensions          = { "Cluster Name" = aws_msk_cluster.primary.cluster_name }
  alarm_actions       = [aws_sns_topic.alarms_primary.arn]
  ok_actions          = [aws_sns_topic.alarms_primary.arn]
}

resource "aws_cloudwatch_metric_alarm" "secondary_health" {
  provider            = aws.secondary
  for_each            = local.cluster_health
  alarm_name          = "emnify-msk-secondary-${each.key}"
  comparison_operator = each.value.op
  evaluation_periods  = 1
  period              = 300
  namespace           = "AWS/Kafka"
  metric_name         = each.value.metric
  statistic           = each.value.stat
  threshold           = each.value.thr
  dimensions          = { "Cluster Name" = aws_msk_cluster.secondary.cluster_name }
  alarm_actions       = [aws_sns_topic.alarms_secondary.arn]
  ok_actions          = [aws_sns_topic.alarms_secondary.arn]
}

resource "aws_cloudwatch_metric_alarm" "replicator_message_lag" {
  provider            = aws.secondary
  alarm_name          = "emnify-msk-repl-a-to-b-MessageLag"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 3
  period              = 300
  namespace           = "AWS/Kafka"
  metric_name         = "MessageLag"
  statistic           = "Maximum"
  threshold           = 50000
  dimensions          = { ReplicatorName = "emnify-msk-repl-a-to-b" }
  alarm_actions       = [aws_sns_topic.alarms_secondary.arn]
}

resource "aws_cloudwatch_metric_alarm" "replicator_failure" {
  provider            = aws.secondary
  alarm_name          = "emnify-msk-repl-a-to-b-ReplicatorFailure"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  evaluation_periods  = 1
  period              = 300
  namespace           = "AWS/Kafka"
  metric_name         = "ReplicatorFailure"
  statistic           = "Sum"
  threshold           = 1
  dimensions          = { ReplicatorName = "emnify-msk-repl-a-to-b" }
  alarm_actions       = [aws_sns_topic.alarms_secondary.arn]
}
