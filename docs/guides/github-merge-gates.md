---
title: "Shared GitHub merge gates"
description: "Solo engineer protections and safe repository rollout."
---

# Shared GitHub merge gates

The same contract applies to every repository: focused PRs, automated review,
resolved feedback, clean automated approval, green project CI on current code,
squash merge, and branch cleanup. Project-specific tests remain authoritative.

```bash
bash scripts/github-gates.sh --org YOUR_ORGANIZATION
bash scripts/github-gates.sh --org YOUR_ORGANIZATION --apply
```

The default command is a read-only audit and exits nonzero for missing or
mismatched managed rules. Review
[`github-pr-gates.ruleset.json`](../../templates/github-pr-gates.ruleset.json)
before explicit application. Apply creates missing rulesets, verifies the result,
and leaves unrelated rulesets intact. It refuses to overwrite drift, including
unexpected bypass actors, rather than silently changing protections.

The policy covers the default branch: zero required human approvals and no last-push approval requirement,
resolved review threads, strict GitHub Actions `CI Gate`,
squash-only PR merges, linear history, and blocked force pushes/deletion. There
are no bypass actors. An administrator is subject to the same merge gate.

Every active repository must emit an always-present `CI Gate` backed by its
project checks. Keep any existing additional required checks. A workflow-level
path filter must not leave a required check permanently expected; route lanes
inside an always-running workflow and justify skips in the aggregate. Never
replace missing project tests with an unconditional successful job.

Repositories without that interface need a CI bootstrap PR. Required checks
fail closed while bootstrap is pending. Retired repositories remain archived;
they are reported as archived and never reactivated by the tool. Do not publish
private repository inventories in public rollout documentation.

The tool uses the existing GitHub CLI and Python 3 standard library. No new
package is installed. Repository-level rulesets let an authorized repository
administrator apply the policy without granting broader organization-admin
OAuth scopes. Original API failures remain visible with a retry action.

This is the solo engineer profile. Automated review and CI provide the review
gates; GitHub must not require a different person to approve the author’s PR.
Current-head automated review is a workflow obligation until the shared review
check is installed; this ruleset alone does not inspect bot review receipts.
