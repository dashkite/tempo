# Recipes

This document provides step-by-step guides for common workflows with `@dashkite/tempo`.

## CLI Recipes

### Initializing and Populating a Metarepo

1. Initialize the parent repository with Git.
2. Add constituent repositories with `tempo add` (`org/name` defaults to `github:org/name`, or pass `provider:org/name`) or bulk-import with `tempo import`.

```bash
tempo add dashkite/url-codex
tempo add codeberg:dashkite/retry
tempo import base-repos.yaml
```

### Cloning and Synchronizing

```bash
tempo clone dashkite/tempo --branch central-park
tempo sync
```

`tempo sync` initializes `.tempo/`, pulls the root repository, clones missing entries into `.tempo/repos/<name>`, ensures root symlinks, and awaits safe pruning of orphaned directories.

### Selecting Repositories and Running Commands

Combine core selectors (`-R`, `-t`, `-i`, `-x`, `-w`) with preset selectors (`--dirty`, `--wrong-branch`, etc.):

```bash
# Run tests on genie-* repos via native shell expansion
tempo exec -R genie-* -- pnpm test

# Check dirty repositories
tempo git status --include-root

# Commit across multiple repos using a two-phase validated plan
tempo git commit -f commit-plan.yaml --dry-run
tempo git commit -f commit-plan.yaml
```

### Resolving Dependency Graphs with `--determined`

```bash
tempo exec "pnpm run build" --determined --batch 4 --retries 6
```

Repositories returning exit code `255` signal `advanced` ("success without quiescence"), triggering a follow-up pass across remaining active repositories until all reach `quiescent` or stagnation is detected.

## Programmatic Recipes

```coffeescript
import { Metarepo, Tempo, Presets } from "@dashkite/tempo"

await Presets.load process.cwd(), Tempo
for await event from Tempo.execute
  repos: await Metarepo.tag [ "core" ], repos: [ "amen" ]
  command: "pnpm test"
  batch: 2
  undefined
```

## See Also

- [Public Interfaces](interfaces.md)
- [API & CLI Reference](reference.md)
- [Testing Guidelines](testing.md)
