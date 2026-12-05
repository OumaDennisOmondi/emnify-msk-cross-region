#!/usr/bin/env bash
# Unplanned failover: promote SECONDARY. Phased; operator does app stop/start between phases.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/config.env"

phase="${1:-}"
usage(){ echo "Usage: $0 <pre|cutover|post|status>"; exit 1; }

get_iam_bootstrap(){ aws kafka get-bootstrap-brokers --region "$1" --cluster-arn "$2" --query BootstrapBrokerStringSaslIam --output text; }
set_ssm(){ aws ssm put-parameter --region "$1" --name "$SSM_PARAM" --type String --overwrite --value "$2" >/dev/null; echo "  updated SSM $SSM_PARAM in $1"; }
show_ssm(){ for r in "$PRIMARY_REGION" "$SECONDARY_REGION"; do v=$(aws ssm get-parameter --region "$r" --name "$SSM_PARAM" --query Parameter.Value --output text 2>/dev/null || echo "<none>"); echo "  [$r] $SSM_PARAM = $v"; done; }

case "$phase" in
  pre)
    echo "== FAILOVER pre =="
    aws kafka describe-replicator --region "$SECONDARY_REGION" --replicator-arn "$FWD_REPLICATOR_ARN" --query ReplicatorState --output text || true
    aws kafka describe-cluster-v2 --region "$SECONDARY_REGION" --cluster-arn "$SECONDARY_CLUSTER_ARN" --query ClusterInfo.State --output text
    echo "Current SSM bootstrap:"; show_ssm
    echo "NEXT (manual): stop producers/consumers on PRIMARY (best effort), then run: $0 cutover"
    ;;
  cutover)
    echo "== FAILOVER cutover =="
    bs=$(get_iam_bootstrap "$SECONDARY_REGION" "$SECONDARY_CLUSTER_ARN")
    echo "Secondary IAM bootstrap: $bs"
    set_ssm "$PRIMARY_REGION" "$bs"
    set_ssm "$SECONDARY_REGION" "$bs"
    echo "NEXT (manual): start/restart apps so they read SSM ($SSM_PARAM) points to SECONDARY. Then run: $0 post"
    ;;
  post)
    echo "== FAILOVER post =="
    show_ssm
    echo "Failover complete. NOTE: unplanned failover may lose a small tail of un-replicated messages (async)."
    ;;
  status) show_ssm ;;
  *) usage ;;
esac
