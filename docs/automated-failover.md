# Automated failover with health-check detection (design)

Last updated: 2026-08-22. Status: design proposal (NOT implemented). Current failover is human-initiated.

## Why this is gated

Automating the AWS-side actions is easy; the hard parts are avoiding split-brain (false-positive failover) and getting heterogeneous applications to actually reconnect. This design keeps strong guardrails and, by default, a manual approval gate.

## Components

1. Detection (functional canary)
   - A canary Lambda performs a real produce + consume against the PRIMARY on a heartbeat topic (same IAM/SCRAM auth as apps), on an EventBridge schedule (e.g., every 60s).
   - It publishes a custom CloudWatch metric PrimaryHealthy (1/0). A functional canary is more reliable than a plain TCP or Route 53 HTTP check because MSK brokers are not a simple HTTP endpoint.
   - Run the canary and the automation from the SECONDARY Region (or a third Region), never the primary, so a primary-Region outage does not disable the detector.

2. Signal aggregation
   - CloudWatch composite alarm combining PrimaryHealthy=0 with cluster health (ActiveControllerCount<1, OfflinePartitionsCount>=1, UnderReplicatedPartitions>0), requiring the condition to be sustained across multiple datapoints to filter transient blips.

3. Decision and orchestration
   - Composite alarm -> SNS -> Step Functions state machine (or an SSM Automation document) that runs the failover: set /kafka/active/bootstrap to the secondary in both Regions, write a DR-state flag (e.g., SSM /kafka/dr/state=SECONDARY), and notify.
   - Guardrails: cooldown/dampener; the DR-state flag to prevent flapping (do not fail over if already failed over); require multiple independent signals; and, by default, a manual-approval step in the state machine (semi-automatic).

4. Client cutover (platform-specific, the hard part)
   - Flipping SSM does not restart apps. Either:
     a. Apps poll/refresh the SSM value (or re-read on connection failure) and rebuild the Kafka client, no restart. Cleanest for automation.
     b. Automation triggers restarts per platform: ECS update-service --force-new-deployment, EKS rollout restart, or ASG instance refresh.

## Stronger AWS-native option: Route 53 ARC

Route 53 Application Recovery Controller provides routing controls (safe on/off switches), readiness checks, and safety rules that prevent both Regions being active at once. Automate flipping the routing control from health signals while ARC safety rules guard against split-brain. Since clients here use SSM (not DNS), add a small controller that maps ARC routing-control state to the SSM parameter.

## Recommendation

Implement detection + a Step Functions runbook with a MANUAL-APPROVAL gate first (fast RTO, low split-brain risk). Move to fully automatic only if RTO requires it, after apps support SSM refresh and guardrails are hardened. Keep FAILBACK manual/planned regardless.

## Control-plane placement

Detector, alarms, and orchestration must live outside the primary Region (secondary or a third Region) so they survive a primary-Region outage.
