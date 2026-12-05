output "primary_cluster_arn" {
  value = aws_msk_cluster.primary.arn
}

output "secondary_cluster_arn" {
  value = aws_msk_cluster.secondary.arn
}

output "primary_bootstrap_iam" {
  value = aws_msk_cluster.primary.bootstrap_brokers_sasl_iam
}

output "secondary_bootstrap_iam" {
  value = aws_msk_cluster.secondary.bootstrap_brokers_sasl_iam
}

output "primary_bootstrap_scram" {
  value = aws_msk_cluster.primary.bootstrap_brokers_sasl_scram
}

output "forward_replicator_arn" {
  value = aws_msk_replicator.forward.replicator_arn
}

output "testclient_instance_id" {
  value = aws_instance.testclient.id
}

output "peering_connection_id" {
  value = aws_vpc_peering_connection.this.id
}
