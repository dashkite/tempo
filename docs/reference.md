# Reference

This document provides the CLI and programmatic API reference for `@dashkite/tempo`.

## CLI Commands

### Workspace Commands

- `tempo clone <metarepo> [-b, --branch <branch>]` — Clones a metarepo and syncs its constituent repositories.
- `tempo sync` — Initializes workspace metadata, pulls root, clones missing repositories, ensures symlinks, and prunes safe orphans.
- `tempo add <repo>` *(alias `a`)* — Registers a repository (`org/name` defaults to `github:org/name`; pass `provider:org/name` such as `codeberg:dashkite/retry` for non-GitHub hosts) and syncs.
- `tempo remove <repo>` *(aliases `rm`, `del`, `delete`)* — Deregisters and deletes a repository and its root symlink.
- `tempo import <path>` — Imports repositories from a YAML manifest file and syncs.
- `tempo tag <tags...> [selectors...]` — Applies metadata tags to matching repositories.
- `tempo untag <tags...> [selectors...]` — Removes metadata tags from matching repositories.

### Execution Commands

- `tempo exec [selectors...] [exec-options...] <command> [arguments...]` — Runs an arbitrary shell command across matching repositories (`passThroughOptions()` enabled so flags after `<command>` pass through cleanly).
- `tempo run [selectors...] [exec-options...] <script> [arguments...]` — Expands and executes a script defined in `.tempo/scripts.yaml`.

### Core Selectors (`selectorOptions`)

All active selectors compose via logical intersection (AND):

- `-R, --repos <repos...>` — Variadic repository names (supports native shell expansion such as `-R genie-*`, trailing-slash normalization from tab completion, and comma-delimited lists; use `--` before a positional `<command>` in `exec`/`run`).
- `-t, --tags <expr>` — Non-variadic tag expression supporting `,` for OR and `+` for AND.
- `-i, --include <file>` — YAML or JSON list of repository names (strings or `{ name }` objects) to include.
- `-x, --exclude <file>` — YAML or JSON list of repository names to exclude.
- `-w, --where <command>` — Shell predicate command; retains repositories exiting with `0`.

### Execution & Output Options

- `-s, --serial` — Sets batch concurrency to `1`.
- `-b, --batch <n>` — Parallel concurrency limit (positive integer, default `6`).
- `-r, --retries <n>` — Intra-pass retry budget per repository (default `0`, or `6` when `--determined` is passed without `-r` and command default is `0`).
- `-d, --determined` — Repeats outer passes until full quiescence or stagnation.
- `-o, --order <file>` — YAML or JSON partial ordering groups (`string[][]`).
- `--json` — Emits deterministic structured JSON to stdout.
- `--log` / `-l, --logfile <file>` — Opt-in writing of JSON event log (to `.tempo/logs/<ISO>.json` or `<file>`).
- `-v, --verbose` — Prints output for all repositories, including quiet runs.
- `-P, --no-progress` — Disables TTY progress rendering.

### Built-In `git` Preset (`tempo git`)

Selectors registered globally on execution, tagging, and topic commands:

- `--dirty`, `--ahead`, `--behind`, `-B, --branch <name>`, `--wrong-branch`.

Subcommands:

- `tempo git status [--all] [--include-root] [selectors...]` — Inspects branch alignment, ahead/behind counts, dirty files, missing repos, and orphans. Sub-repositories expect `<metarepo-name>`; root `"."` expects `rootBranch` from `.tempo/config.yaml` (default `"main"`).
- `tempo git commit` — Two-phase pre-flight validated `shell: false` commits in sweep mode (`[-A|--all] [-a|--modified] -m <msg>`) or plan mode (`-f <plan.yaml | ->`), supporting `repo: "."`, `--dry-run`, and `--allow-branch`.
- `tempo git pull [selectors...]` (`retries: 2`)
- `tempo git push [selectors...]` (`retries: 1`)
- `tempo git switch <branch> [selectors...]` (`retries: 0`)
- `tempo git branch <branch> [selectors...]` (`retries: 1`)
- `tempo git merge <source> [target] [selectors...]` (`retries: 0`)

## Programmatic API

See [Public Interfaces](interfaces.md) for complete MathJax signatures and return contracts.

<example>
```coffeescript
import { Metarepo, Tempo, Presets } from "@dashkite/tempo"

await Presets.load process.cwd(), Tempo
summary = await Metarepo.exec "pnpm test", [],
  repos: [ "genie-coffee", "genie-lint" ]
  batch: 4
```
</example>

## See Also

- [Public Interfaces](interfaces.md)
- [Usage Recipes](recipes.md)
- [Run Algorithm](run-algorithm.md)
- [Technical Notes](technical-notes.md)
