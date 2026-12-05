# Schema registry strategy for cross-Region DR (design)

Last updated: 2026-08-22. Status: design guidance (NOT implemented). MSK Replicator does not replicate a schema registry.

## Key facts (verified against AWS docs)

- AWS Glue Schema Registry is Region-scoped and serverless; a registry is addressed by Region + registry name, is highly available within its Region, and the serdes cache schemas client-side [1][3].
- There is no native cross-Region replication of a Glue registry.
- The invariant: the schema id embedded in each message must resolve to the same schema wherever the consumer runs.

## Can a single central registry be accessed from anywhere?

Yes, functionally. Clients in either Region can call the Glue Schema Registry API in whatever Region hosts it (set the Region in the serde config), and a single registry gives identical schema ids everywhere.

The DR catch: a central registry is a cross-Region dependency and a single point of failure. If it lives in the PRIMARY Region and that Region has the outage you are failing over from, standby consumers cannot resolve new or uncached schemas and deserialization fails. Client-side caching cushions brief blips and already-seen schemas, but not a cold cache or newly introduced schemas.

## Options (by resilience)

1. Central registry in a THIRD, independent Region.
   - Decouples from a primary-Region failure; still a single point of failure and adds cross-Region latency. A third-Region outage breaks both clusters.
2. A registry in EACH Region kept in sync (most resilient; recommended for this DR).
   - Standby is self-sufficient. No native replication, so sync via automation: EventBridge on schema registration -> Lambda copies the schema (and version) to the other Region, or periodic export/import. Must preserve schema names/ids so message-embedded ids resolve identically.
3. Confluent Schema Registry instead of Glue.
   - Run it multi-Region, or replicate its _schemas topic with the MSK Replicator.

## Recommendation

For active/passive DR, favor standby self-sufficiency (option 2) so losing the primary Region does not also break schema resolution. A central registry is operationally simplest but reintroduces exactly the cross-Region dependency DR is meant to remove; only host it centrally if it is in a Region independent of both clusters and made highly available, and accept the dependency.

## Validation to add when implemented

- Produce schema-encoded data in the primary, fail over, and confirm a consumer in the standby resolves the schema and deserializes correctly (cold cache).
- Register a NEW schema while the primary is unavailable and confirm the standby path still works (this is what a central primary-Region registry would fail).

## Sources
- [1] AWS Glue Schema Registry (regional, serverless) | https://docs.aws.amazon.com/glue/latest/dg/schema-registry.html
- [3] AWS Glue FAQ: Schema Registry HA and client-side caching | https://aws.amazon.com/glue/faqs/
