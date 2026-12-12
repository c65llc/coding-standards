# Shared default-branch merge gates

- **Status:** Accepted
- **Date:** 2026-12-12
- **Related:** #257
- **Supersedes:** None

## Context

Written review expectations and GitHub enforcement have drifted. Organization
ruleset administration requires broader OAuth access than repository administration.
Some repositories already have additional protections that must remain intact.

## Decision

Version one default-branch ruleset and apply it at repository scope. Audit by
default, require explicit application, create missing managed rules only, verify
readback, and refuse silent drift updates. Preserve unrelated rulesets and archives.
Use the stable CI Gate interface with repository-specific tests behind it.

## Consequences

Existing access is sufficient for repository enforcement. Repeated audits detect
drift. Missing CI interfaces need bootstrap PRs and remain blocked until reviewed.
Automated review must be clean for the current head; no second person is required.
