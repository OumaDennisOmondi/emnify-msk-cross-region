#!/usr/bin/env bash
# DESTRUCTIVE: deletes ALL emnify-msk-cross-region resources. Usage: ./teardown.sh --yes
# Best-effort and idempotent (safe to re-run). Reads resource ids from ../resources.env.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/../resources.env"

if [ "${1:-}" != "--yes" ]; then
  echo "This DELETES all project resources in $PRIMARY_REGION and $SECONDARY_REGION (account $ACCOUNT):"
  echo "  replicators, MSK clusters, test EC2, VPC peering, VPCs/subnets/SGs/IGW/route-table, SSM param, SNS + alarms, SCRAM secrets, KMS keys (scheduled), IAM roles/profile."
  echo "Re-run with --yes to proceed."
  exit 1
fi

ok(){ echo "[ok] $*"; }
skip(){ echo "[skip] $*"; }

echo "=== 1. Delete replicators ==="
del_replicator(){
  local region="$1" name="$2" arn
  arn=$(aws kafka list-replicators --region "$region" --replicator-name-filter "$name" --query "Replicators[0].ReplicatorArn" --output text 2>/dev/null)
  if [ -n "$arn" ] && [ "$arn" != "None" ]; then
    aws kafka delete-replicator --region "$region" --replicator-arn "$arn" >/dev/null 2>&1 && ok "deleting replicator $name" || skip "replicator $name"
  else skip "replicator $name (not found)"; fi
}
del_replicator "$SECONDARY_REGION" "$FWD_REPLICATOR_NAME"
del_replicator "$PRIMARY_REGION" "$BACK_REPLICATOR_NAME"
echo "Waiting for replicators to delete..."
for i in $(seq 1 60); do
  a=$(aws kafka list-replicators --region "$SECONDARY_REGION" --replicator-name-filter "$FWD_REPLICATOR_NAME" --query "Replicators[0].ReplicatorState" --output text 2>/dev/null)
  b=$(aws kafka list-replicators --region "$PRIMARY_REGION" --replicator-name-filter "$BACK_REPLICATOR_NAME" --query "Replicators[0].ReplicatorState" --output text 2>/dev/null)
  { [ -z "$a" ] || [ "$a" = "None" ]; } && { [ -z "$b" ] || [ "$b" = "None" ]; } && break
  sleep 15
done

echo "=== 2. Terminate test client EC2 ==="
aws ec2 terminate-instances --region "$PRIMARY_REGION" --instance-ids "$TESTCLIENT_EC2" >/dev/null 2>&1 && ok "terminating $TESTCLIENT_EC2" || skip "ec2"
aws ec2 wait instance-terminated --region "$PRIMARY_REGION" --instance-ids "$TESTCLIENT_EC2" 2>/dev/null || true

echo "=== 3. Delete MSK clusters (10-20 min) ==="
aws kafka delete-cluster --region "$PRIMARY_REGION" --cluster-arn "$PRIMARY_CLUSTER_ARN" >/dev/null 2>&1 && ok "deleting primary cluster" || skip "primary cluster"
aws kafka delete-cluster --region "$SECONDARY_REGION" --cluster-arn "$SECONDARY_CLUSTER_ARN" >/dev/null 2>&1 && ok "deleting secondary cluster" || skip "secondary cluster"
echo "Waiting for clusters to delete..."
for i in $(seq 1 90); do
  pa=$(aws kafka describe-cluster-v2 --region "$PRIMARY_REGION" --cluster-arn "$PRIMARY_CLUSTER_ARN" --query ClusterInfo.State --output text 2>/dev/null || echo GONE)
  sa=$(aws kafka describe-cluster-v2 --region "$SECONDARY_REGION" --cluster-arn "$SECONDARY_CLUSTER_ARN" --query ClusterInfo.State --output text 2>/dev/null || echo GONE)
  [ "$pa" = "GONE" ] && [ "$sa" = "GONE" ] && break
  sleep 20
done


echo "=== 4. SSM parameter, SNS topics, CloudWatch alarms ==="
ACCOUNT="<ACCOUNT_ID>"
for r in "$PRIMARY_REGION" "$SECONDARY_REGION"; do
  aws ssm delete-parameter --region "$r" --name "$SSM_PARAM" >/dev/null 2>&1 && ok "ssm param ($r)" || skip "ssm param ($r)"
  topic_arn="arn:aws:sns:$r:$ACCOUNT:$SNS_NAME"
  aws sns delete-topic --region "$r" --topic-arn "$topic_arn" >/dev/null 2>&1 && ok "sns topic ($r)" || skip "sns topic ($r)"
done
aws cloudwatch delete-alarms --region "$PRIMARY_REGION" --alarm-names $ALARMS_PRIMARY >/dev/null 2>&1 && ok "alarms (primary)" || skip "alarms (primary)"
aws cloudwatch delete-alarms --region "$SECONDARY_REGION" --alarm-names $ALARMS_SECONDARY >/dev/null 2>&1 && ok "alarms (secondary)" || skip "alarms (secondary)"

echo "=== 5. SCRAM secrets + KMS keys ==="
for r in "$PRIMARY_REGION" "$SECONDARY_REGION"; do
  aws secretsmanager delete-secret --region "$r" --secret-id "$SECRET_NAME" --force-delete-without-recovery >/dev/null 2>&1 && ok "secret ($r)" || skip "secret ($r)"
  kid=$(aws kms describe-key --region "$r" --key-id "$KMS_ALIAS" --query KeyMetadata.KeyId --output text 2>/dev/null)
  if [ -n "$kid" ] && [ "$kid" != "None" ]; then
    aws kms delete-alias --region "$r" --alias-name "$KMS_ALIAS" >/dev/null 2>&1 || true
    aws kms schedule-key-deletion --region "$r" --key-id "$kid" --pending-window-in-days 7 >/dev/null 2>&1 && ok "kms key scheduled 7d ($r)" || skip "kms ($r)"
  else skip "kms key ($r)"; fi
done

echo "=== 6. VPC peering ==="
aws ec2 delete-vpc-peering-connection --region "$PRIMARY_REGION" --vpc-peering-connection-id "$PEERING" >/dev/null 2>&1 && ok "peering $PEERING" || skip "peering"

echo "=== 7. Test-client networking (eu-central-1) ==="
aws ec2 delete-subnet --region "$PRIMARY_REGION" --subnet-id "$TESTCLIENT_SUBNET" >/dev/null 2>&1 && ok "testclient subnet" || skip "testclient subnet"
aws ec2 delete-route-table --region "$PRIMARY_REGION" --route-table-id "$TESTCLIENT_RT" >/dev/null 2>&1 && ok "testclient route table" || skip "testclient rt (detach assoc if needed)"
aws ec2 detach-internet-gateway --region "$PRIMARY_REGION" --internet-gateway-id "$TESTCLIENT_IGW" --vpc-id "$PRIMARY_VPC" >/dev/null 2>&1 || true
aws ec2 delete-internet-gateway --region "$PRIMARY_REGION" --internet-gateway-id "$TESTCLIENT_IGW" >/dev/null 2>&1 && ok "igw" || skip "igw"

echo "=== 8. Security groups (retry while ENIs release) ==="
del_sg(){ local region="$1" sg="$2" i; for i in $(seq 1 10); do if aws ec2 delete-security-group --region "$region" --group-id "$sg" >/dev/null 2>&1; then ok "sg $sg"; return; fi; sleep 15; done; skip "sg $sg (still in use)"; }
del_sg "$PRIMARY_REGION" "$TESTCLIENT_SG"
del_sg "$PRIMARY_REGION" "$PRIMARY_BROKER_SG"
del_sg "$SECONDARY_REGION" "$SECONDARY_BROKER_SG"

echo "=== 9. Subnets + VPCs ==="
for s in $PRIMARY_SUBNETS_LIST; do aws ec2 delete-subnet --region "$PRIMARY_REGION" --subnet-id "$s" >/dev/null 2>&1 && ok "subnet $s" || skip "subnet $s"; done
for s in $SECONDARY_SUBNETS_LIST; do aws ec2 delete-subnet --region "$SECONDARY_REGION" --subnet-id "$s" >/dev/null 2>&1 && ok "subnet $s" || skip "subnet $s"; done
aws ec2 delete-vpc --region "$PRIMARY_REGION" --vpc-id "$PRIMARY_VPC" >/dev/null 2>&1 && ok "primary vpc" || skip "primary vpc"
aws ec2 delete-vpc --region "$SECONDARY_REGION" --vpc-id "$SECONDARY_VPC" >/dev/null 2>&1 && ok "secondary vpc" || skip "secondary vpc"

echo "=== 10. IAM (test client role/profile + replicator SER) ==="
aws iam remove-role-from-instance-profile --instance-profile-name "$TESTCLIENT_PROFILE" --role-name "$TESTCLIENT_ROLE" >/dev/null 2>&1 || true
aws iam delete-instance-profile --instance-profile-name "$TESTCLIENT_PROFILE" >/dev/null 2>&1 && ok "instance profile" || skip "instance profile"
aws iam delete-role-policy --role-name "$TESTCLIENT_ROLE" --policy-name "$TESTCLIENT_INLINE" >/dev/null 2>&1 || true
aws iam detach-role-policy --role-name "$TESTCLIENT_ROLE" --policy-arn "$SSM_MANAGED" >/dev/null 2>&1 || true
aws iam delete-role --role-name "$TESTCLIENT_ROLE" >/dev/null 2>&1 && ok "testclient role" || skip "testclient role"
aws iam detach-role-policy --role-name "$SER_ROLE" --policy-arn "$SER_MANAGED" >/dev/null 2>&1 || true
aws iam delete-role --role-name "$SER_ROLE" >/dev/null 2>&1 && ok "replicator SER role" || skip "SER role"

echo "=== Teardown complete ==="
echo "Notes:"
echo "- KMS keys are SCHEDULED for deletion (7-day window), not immediately removed."
echo "- If SGs/subnets/VPCs were skipped as in-use, wait for cluster ENIs to release and re-run: ./teardown.sh --yes"
echo "- Cluster resource policies are removed with the clusters."
