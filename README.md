# Tempo
*VCS-decoupled, reactive metarepo orchestration.*

[![Hippocratic License HL3-CORE](https://img.shields.io/static/v1?label=Hippocratic%20License&message=HL3-CORE&labelColor=5e2751&color=bc8c3d)](https://firstdonoharm.dev/version/3/0/core.html)

Tempo is a command-line and programmatic orchestrator for managing a *metarepo* (or polyrepo). It enables developers to coordinate operations across independent constituent repositories as a cohesive collection without merging their version control histories.

## Features

- **VCS-Decoupled Core**: Preserves `.tempo/repos/<name>`, root symlinks, `.tempo/repos.yaml`, `.tempo/scripts.yaml`, and optional `.tempo/config.yaml` behind a pluggable VCS adapter (`Tempo.vcs`).
- **Built-In `git` Preset**: Registers Git VCS operations (`clone`, `pull`, `isSafeToPrune`), Git selectors (`--dirty`, `--ahead`, `--behind`, `-B/--branch`, `--wrong-branch`), and `tempo git` subcommands (`status`, `commit`, `pull`, `push`, `switch`, `branch`, `merge`).
- **Extensible Preset Protocol**: Auto-discovers `tempo-*` and `@scope/tempo-*` packages from `devDependencies` (plus explicit `presets:` in `.tempo/config.yaml`) and exposes `Tempo.vcs`, `Tempo.selector`, `Tempo.topic`, and `Tempo.execute`.
- **Reactive Evolutionary Execution**: Streams structured lifecycle events from an `async function*` scheduler supporting shell commands, async functions, and async generators with `quiescent` (`0`), `advanced` (`255` / `final`), `transient` (intra-pass mulligan & demotion), and `fatal` outcomes.
- **Composable Selectors & Clean Output**: Filters targets by `-R/--repos` (variadic for native shell expansion), `-t/--tags` (`,` OR / `+` AND), `-i/--include`, `-x/--exclude`, `-w/--where`, and preset selectors, with TTY-gated progress, `--json` output, and opt-in `--log` / `--logfile`.

## Installation

Install `@dashkite/tempo` in your metarepo or globally via `pnpm`:

```bash
pnpm add @dashkite/tempo
```

## Usage

Initialize and populate a metarepo with `tempo add` (`org/name` defaults to `github`, or pass an explicit `provider:org/name` such as `codeberg`):

```bash
tempo add dashkite/url-codex
tempo add codeberg:dashkite/retry
```

Inspect status across constituent repositories with the built-in `git` preset:

```bash
tempo git status --include-root
tempo git status -R genie-*
```

Broadcast commands or saved scripts with composable selectors (use `--` after `-R <repos...>` when a positional command follows directly):

```bash
tempo exec -R genie-* -- pnpm test
tempo exec -R genie-* --dirty pnpm test
tempo run build --determined --batch 4
```

## Documentation

- [Public Interfaces](docs/interfaces.md)
- [API & CLI Reference](docs/reference.md)
- [Usage Recipes](docs/recipes.md)
- [Run Algorithm](docs/run-algorithm.md)
- [Technical Notes](docs/technical-notes.md)
- [Testing Guidelines](docs/testing.md)
