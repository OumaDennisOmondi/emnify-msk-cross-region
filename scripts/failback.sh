#!/usr/bin/env bash
# Failback to PRIMARY. Phased; operator does app stop/start between phases.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/config.env"

phase="${1:-}"
usage(){ echo "Usage: $0 <prepare|drain|cutover|restore|status>"; exit 1; }

csv(){ local out=""; local s; for s in "$@"; do out="$out\"$s\","; done; echo "${out%,}"; }
get_iam_bootstrap(){ aws kafka get-bootstrap-brokers --region "$1" --cluster-arn "$2" --query BootstrapBrokerStringSaslIam --output text; }
set_ssm(){ aws ssm put-parameter --region "$1" --name "$SSM_PARAM" --type String --overwrite --value "$2" >/dev/null; echo "  updated SSM in $1"; }
back_replicator_arn(){ aws kafka list-replicators --region "$PRIMARY_REGION" --replicator-name-filter "$BACK_REPLICATOR_NAME" --query "Replicators[0].ReplicatorArn" --output text 2>/dev/null; }

case "$phase" in
  prepare)
    echo "== FAILBACK prepare: create reverse replicator (SECONDARY -> PRIMARY) =="
    existing=$(back_replicator_arn)
    if [ -n "$existing" ] && [ "$existing" != "None" ]; then
      echo "Reverse replicator already exists: $existing"
    else
      kc="[{\"AmazonMskCluster\":{\"MskClusterArn\":\"$SECONDARY_CLUSTER_ARN\"},\"VpcConfig\":{\"SubnetIds\":[$(csv $SECONDARY_SUBNETS)]}},{\"AmazonMskCluster\":{\"MskClusterArn\":\"$PRIMARY_CLUSTER_ARN\"},\"VpcConfig\":{\"SubnetIds\":[$(csv $PRIMARY_SUBNETS)],\"SecurityGroupIds\":[\"$PRIMARY_SG\"]}}]"
      ril="[{\"SourceKafkaClusterArn\":\"$SECONDARY_CLUSTER_ARN\",\"TargetKafkaClusterArn\":\"$PRIMARY_CLUSTER_ARN\",\"TargetCompressionType\":\"NONE\",\"TopicReplication\":{\"TopicsToReplicate\":[\".*\"],\"CopyTopicConfigurations\":true,\"CopyAccessControlListsForTopics\":true,\"DetectAndCopyNewTopics\":true,\"StartingPosition\":{\"Type\":\"EARLIEST\"},\"TopicNameConfiguration\":{\"Type\":\"IDENTICAL\"}},\"ConsumerGroupReplication\":{\"ConsumerGroupsToReplicate\":[\".*\"],\"DetectAndCopyNewConsumerGroups\":true,\"SynchroniseConsumerGroupOffsets\":true,\"ConsumerGroupOffsetSyncMode\":\"LEGACY\"}}]"
      aws kafka create-replicator --region "$PRIMARY_REGION" --replicator-name "$BACK_REPLICATOR_NAME" --service-execution-role-arn "$SER_ARN" --kafka-clusters "$kc" --replication-info-list "$ril"
      echo "Reverse replicator creating (~30 min to RUNNING)."
    fi
    echo "Monitor MessageLag until ~0 (CloudWatch AWS/Kafka, ReplicatorName=$BACK_REPLICATOR_NAME)."
    echo "NEXT (manual): once MessageLag ~0, stop producers on SECONDARY and start on PRIMARY, then run: $0 drain"
    ;;
  drain)
    echo "== FAILBACK drain =="
    echo "Wait until your consumers MaxOffsetLag on SECONDARY reaches 0 (all data processed)."
    echo "NEXT (manual): stop consumers on SECONDARY, then run: $0 cutover"
    ;;
  cutover)
    echo "== FAILBACK cutover: point clients back to PRIMARY =="
    bs=$(get_iam_bootstrap "$PRIMARY_REGION" "$PRIMARY_CLUSTER_ARN")
    set_ssm "$PRIMARY_REGION" "$bs"
    set_ssm "$SECONDARY_REGION" "$bs"
    echo "NEXT (manual): start apps (they read SSM, now PRIMARY). Then run: $0 restore"
    ;;
  restore)
    echo "== FAILBACK restore: remove reverse replicator, verify forward =="
    arn=$(back_replicator_arn)
    if [ -n "$arn" ] && [ "$arn" != "None" ]; then
      read -r -p "Delete reverse replicator $arn ? [y/N] " ans
      if [ "$ans" = "y" ] || [ "$ans" = "Y" ]; then
        aws kafka delete-replicator --region "$PRIMARY_REGION" --replicator-arn "$arn" && echo "delete requested"
      else
        echo "skipped delete"
      fi
    else
      echo "no reverse replicator found"
    fi
    aws kafka describe-replicator --region "$SECONDARY_REGION" --replicator-arn "$FWD_REPLICATOR_ARN" --query ReplicatorState --output text || true
    ;;
  status)
    echo "Forward: $(aws kafka describe-replicator --region "$SECONDARY_REGION" --replicator-arn "$FWD_REPLICATOR_ARN" --query ReplicatorState --output text 2>/dev/null || echo n/a)"
    echo "Reverse: $(back_replicator_arn)"
    ;;
  *) usage ;;
esac
