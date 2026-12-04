# Testing

This document outlines the testing approach and procedures for `@dashkite/tempo`.

## Test Suites

Tests use `@dashkite/amen` and `@dashkite/amen-console` and run in memory or isolated `os.tmpdir()` directories without touching the host metarepo or network remotes:

- `test/scheduler.coffee`: Reactive `async function*` `Repos.run` scheduler tests (`quiescent`, `advanced` / exit `255` / `final`, intra-pass mulligan skipping succeeded repos, `++failures[repo] <= retries` demotion, per-pass retry reset, MD5 stagnation, and `maxPasses`).
- `test/core.coffee`: `Repo.parse`, lazy initialization, mock-VCS `Metarepo` lifecycle (`add`, `remove`, `sync`, `prune`, `import`), selectors and intersection, `Tempo` host protocol, `devDependencies`-only preset discovery, canonical `cwd`/`PWD`, `Console`, and CLI integration.
- `test/git.coffee`: Real temporary Git repositories verifying `GitVCS` (`resolveUrl`, `isSafeToPrune`), parallel inspection (`inspectAll`, `rootBranch` vs `<metarepo-name>`), Git selectors, two-phase `tempo git commit` pre-flight validation and `repo: "."`, and runner subcommands.

## Executing Tests and Linting

Run tests via PNPM or Genie (which compiles sources automatically):

```bash
pnpm test
```

Verify CoffeeScript Dust Bunny lint compliance:

```bash
npx genie lint
```

## See Also

- [Public Interfaces](interfaces.md)
- [API & CLI Reference](reference.md)
- [Technical Notes](technical-notes.md)
