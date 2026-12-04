# The Run Algorithm

`Repos.run(options)` is an `async function*` that yields structured lifecycle events (`run.start`, `pass.start`, `repo.start`, `repo.progress`, `repo.output`, `repo.quiescent`, `repo.advanced`, `repo.retry`, `repo.failed`, `pass.end`, `run.end`) and returns `{ ok, passes, stagnated, durationMs, quiescent, advanced, failed, succeeded, results }`.

## Initialization & Group Construction

- Pass 1 defaults to alphabetical order in a single group (`[ activeRepos.sort() ]`), or reads partial ordering groups from `options.order` (inserting any missing active targets into the first group and pruning non-target or empty groups).
- Subsequent `--determined` passes re-run active non-`final` targets in alphabetical order.
- Per-repository failure counts reset (`failures = {}`) at the start of every outer pass so repositories whose retries were exhausted in an earlier pass receive a fresh retry budget after an upstream repository advances shared state.

## Intra-Pass Execution & Four Outcomes

Within each group, tasks execute with bounded concurrency (`p-limit`, default `batch: 6`, or `batch: 1` with `--serial`):

1. **`quiescent`** *(shell exit `0` or `{ status: "quiescent" }`)*: Completed without shared-state perturbation.
2. **`advanced`** *(shell exit `255` or `{ status: "advanced", final? }`)*: Completed with shared-state perturbation (`passPerturbed = true`). Never increments `failures[repo]` and never triggers intra-pass retries. If `final: true`, the repository is permanently settled and excluded from later outer passes.
3. **`transient`** *(retryable failure with `retries > 0`)*:
   - First group failure (`mulligan == true`): re-runs only the transient-failed repositories in the current group, strictly skipping already-succeeded `quiescent` and `advanced` repositories.
   - Subsequent group failure (`mulligan == false`): increments `failures[repo]`; while `++failures[repo] <= retries`, demotes the repository to `groups[index + 1]`; otherwise emits `repo.failed` (`exhausted: true`).
4. **`fatal`** *(`retryable: false` or `retries == 0`)*: Fails fast immediately without mulligan or demotion.

## Outer Convergence & Stagnation Detection

At the end of each pass, `Repos.run` computes an MD5 fingerprint over `{ quiescent, advanced, failed }` (sorted) and terminates when any of the following hold:

1. `!determined` (single-pass mode).
2. `failed.size == 0 && !passPerturbed` (full quiescence).
3. `passFingerprint` already exists in `history` (terminates with `stagnated = true` even if `passPerturbed == true`).
4. `pass >= maxPasses` (defaults to `Math.max(10, repos.length + 2)`, terminating with `stagnated = true`).
