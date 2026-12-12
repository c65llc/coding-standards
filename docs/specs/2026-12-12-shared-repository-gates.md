# Shared repository workflow and approval gates

- **Status:** Implementing
- **Date:** 2026-12-12
- **Related:** #257

Every repository uses the same merge contract: a focused PR, automated review
with findings addressed, clean automated approval, all required checks green on
current code, resolved review threads, squash merge and branch cleanup.
Project-specific test commands remain authoritative.

A managed repository ruleset protects the default branch with zero required human approvals,
resolved threads, strict GitHub
Actions `CI Gate`, linear history, and blocked deletion/force pushes. It has no
bypass actors. Unrelated existing rulesets remain intact.

The rollout tool defaults to an audit. Explicit --apply creates missing managed
rulesets; it never overwrites drift or edits unrelated protections. Readback
verifies the effective payload and preserves original API error causes. It does
not unarchive repositories or publish private inventories. Archived repositories
remain frozen; their workflow bootstrap waits until deliberate reactivation.

Each active repository needs an always-present CI Gate backed by its actual
checks. Existing pipelines gain a strict aggregate; repositories without CI gain
project-appropriate checks. A required workflow must not disappear due to a
workflow-level path filter. Manual deployment/install jobs are not PR test lanes.

Tests cover default no-write behavior, create-only apply, idempotence, bypass
and approval drift, unrelated protections, archive preservation and API failures.

The ruleset does not itself enforce automated review receipts. A subsequent
workflow change must implement that check before declaring the rollout complete.
