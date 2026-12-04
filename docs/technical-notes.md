# Technical Notes

This document summarizes the architectural principles behind `@dashkite/tempo`.

## The Metarepo Philosophy

A *metarepo* keeps constituent repositories completely distinct in version control while mounting them into `.tempo/repos/<name>` with symbolic links at the metarepo root and a declarative registry in `.tempo/repos.yaml`.

### VCS-Decoupled Core & Preset Protocol

Tempo Core handles workspace layout, selector intersection, script expansion, and reactive multi-repo execution without embedding Git assumptions. Version-control operations, status selectors, and topic commands live in presets registered through the `Tempo` host protocol (`Tempo.vcs`, `Tempo.selector`, `Tempo.topic`, `Tempo.execute`).

The built-in `git` preset loads automatically (unless excluded via `.tempo/config.yaml`), while external `tempo-*` and `@scope/tempo-*` presets are discovered strictly from `devDependencies` in `package.json` or explicit `presets:` entries in `.tempo/config.yaml`.

### Canonical Child Execution Directories

Whenever Tempo or a preset spawns child processes inside a repository, it canonicalizes `cwd` via `FS.realpath` (falling back to `Path.resolve` when creating directories) and exports `PWD` matching the resolved physical path. This prevents symlink boundary mismatches in tools that inspect `PWD`.

## Reactive Evolutionary Execution

Rather than requiring a static topological dependency graph up front, `Repos.run` executes an evolutionary loop over repository groups:

- **`quiescent`** (exit `0`): Repo succeeded with no shared-state perturbation.
- **`advanced`** (exit `255` or `{ status: "advanced", final? }`): Repo succeeded and mutated shared state; never increments failure counters and triggers re-verification in subsequent `--determined` passes unless `final: true`.
- **`transient`**: Retried once via an intra-pass mulligan (skipping already-succeeded repos in the group) and then demoted to subsequent groups while `++failures[repo] <= retries`.
- **`fatal`**: Fails fast immediately without mulligans or demotions.

Outer `--determined` passes reset per-repo failure budgets and halt cleanly on full quiescence, identical outcome MD5 fingerprint (stagnation), or `maxPasses`.

## See Also

- [Public Interfaces](interfaces.md)
- [Run Algorithm](run-algorithm.md)
- [Testing Guidelines](testing.md)
