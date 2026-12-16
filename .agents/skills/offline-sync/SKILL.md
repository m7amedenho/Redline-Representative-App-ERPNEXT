---
name: offline-sync
description: Investigate Drift queue, retry, cache and offline replay behavior.
---

Read AGENTS.md and docs/PROJECT_MAP.md first.

1. Trace enqueue through sync_job_type.dart, sync_engine.dart and sync_queue_screen.dart.
2. Document the durable key, draft checkpoint and session boundary for each write.
3. Simulate offline start, lost response, restart and account switch. Assert one business effect and preserve ambiguous jobs for review.
