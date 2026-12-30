# Plan: gate caching and tiering (less CI, same rigor)

Status: proposal 2026-12-22.

## Problem

Gates are re-run on identical content (same tree, same lockfile), and
the gate set is chosen by habit rather than by the change's blast
radius. Both cost wall-clock without adding evidence.

## 1. Content-hash gate cache

Pattern: the `content-hash-cache-pattern` skill (SHA-256 of the inputs,
path-independent cache key).

- Key = hash(git tree of the crate + lockfile + toolchain version + gate

  command). Value = verdict + log pointer.

- Store: `.ecc/gate-cache/<key>.json` in the repo (or the Forgejo runner

  cache volume `runner-cache` on the NAS).

- Hit = skip execution, attach the cached log to the job.
- Invalidation is automatic: any input change changes the key.

Expected: docs-only and repeated pushes to the same tree skip everything;
the kestrel-class workspaces stop re-paying for unchanged crates.

## 2. Mechanical tiering

The policy already classifies changes (AGENTS.md blast-radius triage):

| Tier | Change class | Gate set |
|---|---|---|
| T1 | docs, comments, tooling | fmt + lint of touched files |
| T2 | control-plane, config, ops scripts | full test suite + audits |
| T3 | numeric hot paths, money, crypto | T2 + sanitizers (ASan/UBSan/miri), constraint tests |

Enforce it: a small script classifies the diff (path globs + touched
crate kinds) and emits the gate set. No human memory involved.

## 3. Parallel lanes

Gates are independent once the build artifact exists: run
test / clippy / fmt / audit / deny concurrently (`xargs -P` or nextest
partitions) instead of sequentially. We already do this by hand; make it
the default in rust-kit's workflow.

## 4. What NOT to cut

- The security audits (cargo-audit/deny) on dependency changes.
- Anything touching money paths or crypto.
- The release gate on `always()` semantics (ADR-0023).

## Success criteria

- Median CI wall-clock down 40%+ with identical pass/fail verdicts on a

  replay of the last 50 runs.

- Cache hit rate visible in job summaries.
