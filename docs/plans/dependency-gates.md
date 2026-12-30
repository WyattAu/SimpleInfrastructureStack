# Plan: dependency gates fleet-wide (cargo-deny + audit)

Status: proposal 2026-12-22.

## Why

The kestrel wasmtime RUSTSEC advisories (RUSTSEC-2026-0691/0692/0693)
were found by a human-driven session. The same class exists in every
workspace; a fleet-wide automated gate finds them at PR time instead.

## What

1. **`cargo-deny` in rust-kit's CI** (one shared workflow, so every

   repo that consumes the kit gets it):

   - `[advisories]` - vulnerability + yanked gates.
   - `[licenses]` - allowlist matching the estate's actual usage.
   - `[bans]` - duplicate-crate warnings (the 73-crate fresco and 400-repo

     estate benefit most).

   - `[sources]` - only crates.io + approved git sources (kills the

     unpinned-git-dep class, e.g. KP's axum-stack).

2. **A weekly estate sweep**: `cargo audit` across every workspace that

   has a Cargo.lock, results to Telegram (state-change only).

3. **SBOM + trivy** on published images (EIR push step).
4. **Image source policy**: each stack's images come from EIR or

   upstream, declared explicitly. EIR's tag GC has already orphaned live
   pins (postgres:17-alpine was gone while stacks referenced it).

## denylist.toml sketch

```toml
[advisories]
db-urls = ["<https://github.com/rustsec/advisory-db">]
yanked = "deny"

[bans]
multiple-versions = "warn"

[sources]
unknown-registry = "deny"
unknown-git = "deny"
```

## Success criteria

- Every WyattAu workspace with CI runs deny on PRs.
- Weekly sweep reports zero *new* advisories.
- No unpinned git dependency in any CI-gated repo.
