# Public Interfaces

This document defines the public programmatic interfaces exported by `@dashkite/tempo` (`src/index.coffee`) and its built-in `git` preset.
The library entrypoint is side-effect-free and suitable for bundled consumers.

## Exported Namespaces (`src/index.coffee`)

- `Metarepo`: High-level workspace lifecycle and command execution facade.
- `Repo`: Repository specifier parsing, equality, persistence, and tagging.
- `Repos`: Registry persistence, selector filtering, and reactive scheduler.
- `Tempo`: Preset host protocol (`vcs`, `selector`, `topic`, `execute`).
- `Vcs`: Active VCS adapter registry and fail-safe pruning guard.
- `Presets`: Preset resolution and `devDependencies` auto-discovery loader.
- `Script`, `Scripts`: `.tempo/scripts.yaml` loader and argument expansion.
- `GitPreset`: Built-in Git preset initializer `(Tempo) \dashrightarrow \emptyset`.

## `Metarepo`

- $Metarepo.initialize: (root?) \dashrightarrow \emptyset$ — Lazily creates `.tempo/repos`, `.tempo/repos.yaml`, `.tempo/scripts.yaml`, and `.gitignore` entries.
- $Metarepo.resolve: (name, root?) \to string$ — Returns `.tempo/repos/<name>` path.
- $Metarepo.loadConfig: (root?) \dashrightarrow object$ — Reads optional `.tempo/config.yaml`.
- $Metarepo.add: (specifier, options?) \dashrightarrow object$ — Initializes, registers, and syncs a repository.
- $Metarepo.remove: (specifier, options?) \dashrightarrow object$ — Deregisters and removes repository directory and root symlink.
- $Metarepo.clone: (specifier, options?) \dashrightarrow object$ — Clones a metarepo and syncs constituent repositories.
- $Metarepo.sync: (options?) \dashrightarrow \{ pruned, skipped \}$ — Initializes, pulls root, clones missing repos, repairs symlinks, and awaits `prune`.
- $Metarepo.prune: (options?) \dashrightarrow \{ pruned, skipped \}$ — Scans `.tempo/repos/` and removes only VCS-verified safe orphans.
- $Metarepo.import: (filePath, options?) \dashrightarrow object[]$ — Imports repositories from a YAML manifest via `js-yaml` and syncs.
- $Metarepo.exec: (command, args?, options?) \dashrightarrow Summary$ — Finds matching repos and drains `Repos.run` without mutating workspace files.
- $Metarepo.run: (script, args?, options?) \dashrightarrow Summary$ — Resolves `.tempo/scripts.yaml` entry and drains `Repos.run`.
- $Metarepo.tag: (tags, options?) \dashrightarrow object[]$ — Applies tags to matching repositories.
- $Metarepo.untag: (tags, options?) \dashrightarrow object[]$ — Removes tags from matching repositories.

## `Repo` & `Repos`

- $Repo.parse: (specifier) \to \{ provider, organization, name \}$ — Defaults `provider` to `"github"` for `org/name`; throws on malformed input.
- $Repo.same: (a, b) \to boolean$ — Compares normalized repository identity.
- $Repo.save: (repo, root?) \dashrightarrow \emptyset$
- $Repo.tag: (repo, tags, root?) \dashrightarrow \emptyset$
- $Repo.untag: (repo, tags, root?) \dashrightarrow \emptyset$
- $Repos.load: (root?) \dashrightarrow object[]$
- $Repos.get: (name, root?) \dashrightarrow object | undefined$
- $Repos.add: (repo, root?) \dashrightarrow object$
- $Repos.remove: (repo, root?) \dashrightarrow \emptyset$
- $Repos.find: (options?, context?) \dashrightarrow object[]$ — Applies core and preset selectors via logical intersection.
- $Repos.run: (options) \dashrightarrow AsyncGenerator\langle Event, Summary \rangle$ — Reactive evolutionary scheduler yielding structured lifecycle events and returning `{ ok, passes, stagnated, durationMs, quiescent, advanced, failed, succeeded, results }`.

## `Tempo`, `Vcs`, `Presets` & `Scripts`

- $Tempo.vcs: (adapter, options?) \to adapter$ — Validates `{ resolveUrl, clone, pull, isSafeToPrune }` and registers the active VCS adapter (`{ override: true }` to replace).
- $Tempo.selector: (flagSpec, description, predicate, options?) \to descriptor$ — Registers a composable CLI/query repository selector.
- $Tempo.topic: (name, description, configure) \to topic$ — Claims a single-owner CLI topic namespace.
- $Tempo.execute: (options) \dashrightarrow AsyncGenerator\langle Event, Summary \rangle$ — Delegates to `Repos.run`.
- $Vcs.isSafeToPrune: (\{ cwd, name \}) \dashrightarrow boolean$ — Fail-safe `false` when no VCS adapter is registered.
- $Presets.resolve: (\{ devDependencies?, presets?, exclude? \}) \to string[]$ — Resolves `tempo-*` packages strictly from `devDependencies` plus explicit `presets`.
- $Presets.load: (root?, tempo?) \dashrightarrow string[]$ — Loads built-in `git` preset (unless excluded) followed by resolved external presets.
- $Scripts.find: (name, root?) \dashrightarrow string$
- $Script.expand: (text, args?) \to string$

## See Also

- [Reference](reference.md)
- [Run Algorithm](run-algorithm.md)
- [Technical Notes](technical-notes.md)
