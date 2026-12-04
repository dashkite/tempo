import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import FS from "node:fs/promises"
import Path from "node:path"
import { Repos, Tempo } from "../src"
import { withTempDir } from "./helpers"

collectEvents = ( iterator ) ->
  events = []
  summary = undefined
  loop
    step = await iterator.next()
    if step.done
      summary = step.value
      break
    else
      events.push step.value
  { events, summary }

suite = test "Scheduler", [

  test "emits lifecycle events for async and generator tasks", ->
    repos = [{ name: "alpha" }, { name: "beta" }]
    iterator = Tempo.execute
      repos: repos
      batch: 2
      task: ({ repo }) ->
        if repo.name == "alpha"
          asyncGenerator = ->
            await Promise.resolve()
            yield { type: "progress", current: 1, total: 2, message: "half" }
            yield { type: "output", stream: "stdout", chunk: "working\n" }
            { type: "quiescent" }
          asyncGenerator()
        else
          { status: "quiescent" }

    { events, summary } = await collectEvents iterator
    types = events.map ( event ) -> event.type
    assert types.includes "run.start"
    assert types.includes "pass.start"
    assert types.includes "repo.start"
    assert types.includes "repo.progress"
    assert types.includes "repo.output"
    assert types.includes "repo.quiescent"
    assert types.includes "pass.end"
    assert types.includes "run.end"
    assert.equal summary.ok, true
    assert.equal summary.passes, 1
    assert.equal summary.stagnated, false
    assert.deepEqual summary.quiescent, [ "alpha", "beta" ]
    assert.deepEqual summary.failed, []

  test "mulligan strictly skips already-succeeded repos in the group", ->
    calls = { a: 0, b: 0, c: 0 }
    repos = [{ name: "a" }, { name: "b" }, { name: "c" }]
    iterator = Repos.run
      repos: repos
      retries: 1
      batch: 3
      task: ({ repo }) ->
        calls[ repo.name ] += 1
        if repo.name == "a"
          { status: "quiescent" }
        else if repo.name == "b"
          { status: "advanced", final: true }
        else if calls.c == 1
          { status: "failed", retryable: true, error: "transient" }
        else
          { status: "quiescent" }

    { events, summary } = await collectEvents iterator
    assert.equal summary.ok, true
    assert.equal calls.a, 1
    assert.equal calls.b, 1
    assert.equal calls.c, 2
    retries = events.filter ( event ) -> event.type == "repo.retry"
    assert.equal retries.length, 1
    assert.equal retries[ 0 ].repo, "c"
    assert.equal retries[ 0 ].reason, "mulligan"

  test "enforces ++failures[repo] <= retries demotion and exhaustion", ->
    calls = 0
    iterator = Repos.run
      repos: [{ name: "flaky" }]
      retries: 2
      task: ->
        calls += 1
        { status: "failed", retryable: true, error: "always fails" }

    { events, summary } = await collectEvents iterator
    assert.equal calls, 6
    assert.equal summary.ok, false
    assert.deepEqual summary.failed, [ "flaky" ]
    demotes = events.filter ( event ) ->
      ( event.type == "repo.retry" ) && ( event.reason == "demote" )
    assert.equal demotes.length, 2
    assert.equal demotes[ 0 ].attempt, 1
    assert.equal demotes[ 1 ].attempt, 2
    failedEvents = events.filter ( event ) -> event.type == "repo.failed"
    assert.equal failedEvents.length, 1
    assert.equal failedEvents[ 0 ].exhausted, true

  test "fails fast without retry on fatal or retries: 0", ->
    calls = 0
    iterator = Repos.run
      repos: [{ name: "fatal-repo" }, { name: "zero-retry" }]
      retries: 3
      task: ({ repo }) ->
        calls += 1
        if repo.name == "fatal-repo"
          { status: "failed", retryable: false, error: "bad syntax" }
        else
          { status: "quiescent" }

    { events, summary } = await collectEvents iterator
    assert.equal calls, 2
    assert.equal summary.ok, false
    assert.deepEqual summary.failed, [ "fatal-repo" ]
    assert.deepEqual summary.quiescent, [ "zero-retry" ]
    retries = events.filter ( event ) -> event.type == "repo.retry"
    assert.equal retries.length, 0

  test "treats shell exit 255 as advanced and converges across passes", ->
    await withTempDir "tempo-shell-255-", ( root ) ->
      repoDir = Path.join root, ".tempo", "repos", "pkg"
      await FS.mkdir repoDir, recursive: true
      cmd = "if [ -f advanced.flag ]; then exit 0; " +
        "else touch advanced.flag; exit 255; fi"
      iterator = Repos.run
        root: root
        repos: [{ name: "pkg" }]
        determined: true
        retries: 0
        command: cmd

      { events, summary } = await collectEvents iterator
      assert.equal summary.ok, true
      assert.equal summary.passes, 2
      assert.equal summary.stagnated, false
      assert.deepEqual summary.quiescent, [ "pkg" ]
      advanced = events.filter ( event ) -> event.type == "repo.advanced"
      assert.equal advanced.length, 1
      assert.equal advanced[ 0 ].final, false

  test "resets failures per outer pass and converges after upstream", ->
    sharedPublished = false
    attempts = { upstream: 0, downstream: 0 }
    iterator = Repos.run
      repos: [
        { name: "downstream" }
        { name: "noop" }
        { name: "upstream" }
      ]
      order: [[ "downstream" ], [ "noop" ], [ "upstream" ]]
      determined: true
      retries: 1
      batch: 1
      task: ({ repo }) ->
        if repo.name == "noop"
          { status: "quiescent" }
        else
          attempts[ repo.name ] += 1
          if repo.name == "upstream"
            if !sharedPublished
              sharedPublished = true
              { status: "advanced", final: false }
            else
              { status: "quiescent" }
          else
            if sharedPublished
              { status: "quiescent" }
            else
              { status: "failed", retryable: true, error: "missing upstream" }

    { summary } = await collectEvents iterator
    assert.equal summary.ok, true
    assert.equal summary.passes, 2
    assert.equal summary.stagnated, false
    assert.deepEqual summary.quiescent, [ "downstream", "noop", "upstream" ]
    assert.equal attempts.downstream, 5

  test "excludes final: true advanced repos from subsequent passes", ->
    calls = { settled: 0, follower: 0 }
    iterator = Repos.run
      repos: [{ name: "settled" }, { name: "follower" }]
      determined: true
      retries: 0
      task: ({ repo }) ->
        calls[ repo.name ] += 1
        if repo.name == "settled"
          { status: "advanced", final: true }
        else
          { status: "quiescent" }

    { summary } = await collectEvents iterator
    assert.equal summary.ok, true
    assert.equal summary.passes, 2
    assert.equal calls.settled, 1
    assert.equal calls.follower, 2
    assert.deepEqual summary.advanced, [ "settled" ]
    assert.deepEqual summary.quiescent, [ "follower" ]

  test "detects stagnation when passFingerprint repeats even if perturbed", ->
    calls = 0
    iterator = Repos.run
      repos: [{ name: "oscillator" }]
      determined: true
      retries: 0
      task: ->
        calls += 1
        { status: "advanced", final: false }

    { events, summary } = await collectEvents iterator
    assert.equal calls, 2
    assert.equal summary.passes, 2
    assert.equal summary.stagnated, true
    passEnds = events.filter ( event ) -> event.type == "pass.end"
    assert.equal passEnds[ 0 ].stagnated, false
    assert.equal passEnds[ 1 ].stagnated, true

  test "enforces maxPasses cap on non-repeating state", ->
    passCount = 0
    iterator = Repos.run
      repos: [{ name: "a" }, { name: "b" }]
      determined: true
      retries: 0
      maxPasses: 3
      task: ({ repo }) ->
        if repo.name == "a"
          passCount += 1
        if ( passCount % 2 ) == 1
          if repo.name == "a"
            { status: "advanced", final: false }
          else
            { status: "quiescent" }
        else
          if repo.name == "a"
            { status: "quiescent" }
          else
            { status: "advanced", final: false }

    { summary } = await collectEvents iterator
    assert.equal summary.passes, 3
    assert.equal summary.stagnated, true

]

export default suite
