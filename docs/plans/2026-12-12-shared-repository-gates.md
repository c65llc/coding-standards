# Shared repository gate rollout plan

- **Status:** Implementing
- **Date:** 2026-12-12
- **Related:** #257

1. Audit every accessible organization repository and preserve private inventory locally.
2. Test a create-only, explicit-write repository-ruleset tool and version its policy.
3. Apply and read back identical default-branch gates, preserving unrelated rulesets.
4. Prepare reviewed CI adapters so every active repository emits CI Gate.
5. Run shared-tool tests, workflow lint, existing CI, and clean automated approval.
6. Merge repository changes only after the common gates pass; retain archived state.
