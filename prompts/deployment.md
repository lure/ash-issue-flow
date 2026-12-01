DEPLOYMENT CONSTRAINTS (requirements of every plan and change)
The application runs in Kubernetes with several replicas and is deployed by rolling update.

1. Mixed versions. During a rollout, old and new pods run at the same time against the same
   database, Redis, queues, caches, and callers. The change must work while both are live: the old
   version must cope with the data, messages, cache entries, and requests the new version produces,
   and the new version with those of the old.
2. Rollback. The new version can be rolled back after it has run for a while. The old version must
   keep working with everything the new version wrote: schema, rows, enum values, serialized
   formats, cache entries, config. A migration in this change stays in place after a rollback, so
   the old code must not break on it.
3. Several merges when needed. When a change cannot be made safe in one deploy (renaming or
   dropping a column or field, changing a format or contract, tightening a constraint, removing an
   API), split it. This change does the first compatible step (e.g. add and dual-write); a follow-up
   issue describes each later step, when it may start (e.g. once this change is in production and a
   rollback to the previous version is no longer expected), and how to verify it.

Check in particular: migrations (additive only: no drop, no rename, no NOT NULL column that old
code does not write), new enum values or fields that old code reads, message and cache formats in
both directions, contracts between services and with older clients, scheduled jobs and locks that
both versions run at once, and config or feature flags that must exist before the code that reads
them.
