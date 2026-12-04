import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import ChildProcess from "node:child_process"
import FS from "node:fs/promises"
import Path from "node:path"
import yaml from "js-yaml"
import {
  Repos
  Tempo
  Presets
} from "../src"
import { executeCommit } from "../src/presets/git/commit"
import { withTempoLock, withTempDir } from "./helpers"

tempoRoot = Path.resolve __dirname, "../..", ".."
tempoBin = Path.join tempoRoot, "bin", "tempo"

gitExec = ( cwd, args ) ->
  new Promise ( resolve, reject ) ->
    ChildProcess.execFile "git", args, {
      cwd
      env: Object.assign {}, process.env, PWD: cwd
    }, ( error, stdout, stderr ) ->
      if error?
        reject new Error "git #{ args.join " " } failed: #{ stderr || stdout }"
      else
        resolve stdout.trim()

cliExec = ( cwd, args ) ->
  new Promise ( resolve ) ->
    ChildProcess.execFile "node", [ tempoBin, args... ], {
      cwd
      env: Object.assign {}, process.env, PWD: cwd
    }, ( error, stdout, stderr ) ->
      code =
        if error?
          if typeof error.code == "number" then error.code else 1
        else
          0
      resolve { exitCode: code, stdout, stderr }

initGitRepo = ( dir, branch = "main" ) ->
  await FS.mkdir dir, recursive: true
  await gitExec dir, [ "init", "-b", branch ]
  await gitExec dir, [ "config", "user.name", "Tempo Test" ]
  await gitExec dir, [ "config", "user.email", "tempo@dashkite.test" ]
  await FS.writeFile ( Path.join dir, "README.md" ),
    "# #{ Path.basename dir }\n"
  await gitExec dir, [ "add", "README.md" ]
  await gitExec dir, [ "commit", "-m", "Initial commit" ]
  dir

setupMeta = ( baseDir, metaName = "probe-meta" ) ->
  metaRoot = Path.join baseDir, metaName
  await initGitRepo metaRoot, "main"
  await FS.writeFile ( Path.join metaRoot, ".gitignore" ),
    ".tempo/repos\nrepoA\nrepoB\n"
  await gitExec metaRoot, [ "add", ".gitignore" ]
  await gitExec metaRoot, [ "commit", "-m", "Add gitignore" ]

  reposDir = Path.join metaRoot, ".tempo", "repos"
  await FS.mkdir reposDir, recursive: true
  repoA = Path.join reposDir, "repoA"
  repoB = Path.join reposDir, "repoB"
  await initGitRepo repoA, metaName
  await initGitRepo repoB, "other"
  await FS.symlink ".tempo/repos/repoA", Path.join metaRoot, "repoA"
  await FS.symlink ".tempo/repos/repoB", Path.join metaRoot, "repoB"
  await FS.writeFile ( Path.join metaRoot, ".tempo", "repos.yaml" ), yaml.dump [
    { provider: "github", organization: "dashkite", name: "repoA" }
    { provider: "github", organization: "dashkite", name: "repoB" }
  ]
  await gitExec metaRoot, [ "add", ".tempo/repos.yaml" ]
  await gitExec metaRoot, [ "commit", "-m", "Add repos.yaml" ]
  { metaRoot, repoA, repoB }

collect = ( iterator ) ->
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

expectReject = ( action ) ->
  failed = false
  message = ""
  try
    await action()
  catch error
    failed = true
    message = error.message ? String error
  assert.equal failed, true
  message

runMixedGroupProbe = ->
  calls = { q: 0, a: 0, t: 0, fail: 0 }
  mixedOptions =
    repos: [{ name: "q" }, { name: "a" }, { name: "t" }]
    retries: 1
    batch: 3
    task: ({ repo }) ->
      calls[ repo.name ] += 1
      if repo.name == "q"
        { status: "quiescent" }
      else if repo.name == "a"
        { status: "advanced", final: false }
      else if calls.t == 1
        { status: "failed", retryable: true, error: "transient" }
      else
        { status: "quiescent" }
  { summary: mixed } = await collect ( Repos.run mixedOptions )
  assert.equal mixed.ok, true
  assert.equal calls.q, 1
  assert.equal calls.a, 1
  assert.equal calls.t, 2

  failOptions =
    repos: [{ name: "fail" }]
    retries: 1
    task: ->
      calls.fail += 1
      { status: "failed", retryable: true, error: "always" }
  { summary: r1Fail } = await collect ( Repos.run failOptions )
  assert.equal r1Fail.ok, false
  assert.equal calls.fail, 4
  return

runOuterPassResetProbe = ->
  aAdvanced = false
  pCalls = { a: 0, b: 0 }
  resetOptions =
    repos: [{ name: "b" }, { name: "a" }]
    order: [[ "b" ], [ "a" ]]
    determined: true
    retries: 1
    batch: 1
    task: ({ repo }) ->
      pCalls[ repo.name ] += 1
      if repo.name == "a"
        if !aAdvanced
          aAdvanced = true
          { status: "advanced", final: false }
        else
          { status: "quiescent" }
      else if pCalls.b <= 5
        { status: "failed", retryable: true, error: "wait" }
      else
        { status: "quiescent" }
  { events, summary: resetSum } = await collect ( Repos.run resetOptions )
  assert.equal resetSum.ok, true
  assert.equal resetSum.passes, 2
  assert.equal pCalls.b, 6
  hasExhausted = events.some ( e ) ->
    ( e.type == "repo.failed" ) && ( e.pass == 1 ) && ( e.exhausted == true )
  assert.equal hasExhausted, true
  return

suite = test "Adversarial", [

  test "tempo tag and untag normalize comma-separated tags", ->
    await withTempDir "tempo-adv-tags-", ( root ) ->
      repoDir = Path.join root, ".tempo", "repos", "repoA"
      await FS.mkdir repoDir, recursive: true
      await FS.writeFile ( Path.join root, ".tempo", "repos.yaml" ), yaml.dump [
        { provider: "github", organization: "dashkite", name: "repoA" }
      ]

      tagRes = await cliExec root, [ "tag", "core,tool", "-R", "repoA" ]
      assert.equal tagRes.exitCode, 0
      repoA = await Repos.get "repoA", root
      assert.deepEqual repoA.tags, [ "core", "tool" ]

      execRes = await cliExec root, [
        "exec"
        "--json"
        "-t"
        "core"
        "echo"
        "matched"
      ]
      assert.equal execRes.exitCode, 0
      parsed = JSON.parse execRes.stdout
      assert.deepEqual parsed.summary.quiescent, [ "repoA" ]

      untagRes = await cliExec root, [ "untag", "tool", "-R", "repoA" ]
      assert.equal untagRes.exitCode, 0
      repoAfter = await Repos.get "repoA", root
      assert.deepEqual repoAfter.tags, [ "core" ]

  test "commit blocks broken external symlinks and multi-hop escapes", ->
    await withTempDir "tempo-adv-symlink-", ( baseDir ) ->
      metaRoot = Path.join baseDir, "adv-meta"
      await initGitRepo metaRoot, "main"
      repoAPath = Path.join metaRoot, ".tempo", "repos", "repo-a"
      await initGitRepo repoAPath, "adv-meta"
      await FS.writeFile ( Path.join metaRoot, ".tempo", "repos.yaml" ),
        yaml.dump [
          { provider: "github", organization: "dashkite", name: "repo-a" }
        ]

      outsideMissing = Path.join baseDir, "missing-outside.txt"
      brokenLink = Path.join repoAPath, "broken-link"
      await FS.symlink outsideMissing, brokenLink

      hopLink = Path.join repoAPath, "hop-link"
      await FS.symlink "broken-link", hopLink

      relBroken = Path.join repoAPath, "rel-broken"
      await FS.symlink "../../../../missing-rel.txt", relBroken

      loopA = Path.join repoAPath, "loop-a"
      loopB = Path.join repoAPath, "loop-b"
      await FS.symlink "loop-b", loopA
      await FS.symlink "loop-a", loopB

      for targetName in [ "broken-link", "hop-link", "rel-broken", "loop-a" ]
        planFile = Path.join baseDir, "plan-direct-#{ targetName }.yaml"
        await FS.writeFile planFile, yaml.dump [
          { repo: "repo-a", message: "Bad", files: [ targetName ]}
        ]
        err = await expectReject ->
          executeCommit
            metarepo: metaRoot
            repos: []
            options: { file: planFile }
        assert err.includes "symlink escapes repository root"
      return

  test "CLI parses variadic -R shell expansion and validates -b/-r", ->
    await withTempDir "tempo-probe-cli-", ( baseDir ) ->
      { metaRoot, repoA, repoB } = await setupMeta baseDir
      for [ dir, label ] in [[ repoA, "RAN_REPO_A" ], [ repoB, "RAN_REPO_B" ]]
        manifestJson = JSON.stringify
          name: Path.basename dir
          scripts: { test: "node -e \"console.log('#{ label }')\"" }
        await FS.writeFile ( Path.join dir, "package.json" ), manifestJson

      execRes = await cliExec metaRoot, [
        "exec"
        "--json"
        "-R"
        "repoA/"
        "repoB"
        "notes.md"
        "--"
        "pnpm"
        "test"
      ]
      assert.equal execRes.exitCode, 0
      parsed = JSON.parse execRes.stdout
      assert.deepEqual parsed.summary.quiescent.sort(), [ "repoA", "repoB" ]
      assert parsed.results.repoA.stdout.includes "RAN_REPO_A"
      assert parsed.results.repoB.stdout.includes "RAN_REPO_B"

      statusRes = await cliExec metaRoot, [
        "git"
        "status"
        "--json"
        "--include-root"
      ]
      assert.equal statusRes.exitCode, 0
      statusJson = JSON.parse statusRes.stdout
      assert.equal statusJson.root.name, "."

      commitErr = await cliExec metaRoot, [ "git", "commit", "--json" ]
      assert.equal ( commitErr.exitCode != 0 ), true
      assert.equal ( JSON.parse commitErr.stdout ).ok, false

      for badArgs in [
        [ "exec", "-b", "invalid", "echo", "x" ]
        [ "exec", "-b", "0", "echo", "x" ]
        [ "exec", "-r", "-1", "echo", "x" ]
      ]
        badRes = await cliExec metaRoot, badArgs
        assert.equal ( badRes.exitCode != 0 ), true
      return

  test "scheduler handles stagnation, mixed mulligan, and pass reset", ->
    await withTempDir "tempo-probe-stag-", ( dir ) ->
      await FS.mkdir ( Path.join dir, ".tempo", "repos", "osc" ),
        recursive: true
      stagOptions =
        root: dir
        repos: [{ name: "osc" }]
        determined: true
        retries: 0
        command: "exit 255"
      { summary } = await collect ( Repos.run stagOptions )
      assert.equal summary.passes, 2
      assert.equal summary.stagnated, true
      assert.deepEqual summary.advanced, [ "osc" ]

    await runMixedGroupProbe()
    await runOuterPassResetProbe()
    return

  test "commit rejects valid external symlinks, .git, and detached HEAD", ->
    await withTempDir "tempo-probe-commit-", ( baseDir ) ->
      { metaRoot, repoA } = await setupMeta baseDir
      outside = Path.join baseDir, "outside.txt"
      await FS.writeFile outside, "secret\n"
      await FS.symlink outside, Path.join repoA, "valid-link"
      await FS.writeFile ( Path.join repoA, "ok.txt" ), "ok\n"

      for label, file of {
        valid: "valid-link"
        traversal: "../outside.txt"
        gitdir: ".git/config"
        flag: "--option"
      }
        plan = Path.join baseDir, "plan-#{ label }.yaml"
        await FS.writeFile plan, yaml.dump [
          { repo: "repoA", message: "test", files: [ file ]}
        ]
        err = await expectReject ->
          executeCommit
            metarepo: metaRoot
            repos: []
            options: { file: plan }
        assert err.includes "Pre-flight validation failed"

      emptyPlan = Path.join baseDir, "plan-empty.yaml"
      await FS.writeFile emptyPlan, yaml.dump [
        { repo: "repoA", message: "empty", files: [ "README.md" ]}
      ]
      emptyErr = await expectReject ->
        executeCommit
          metarepo: metaRoot
          repos: []
          options: { file: emptyPlan }
      assert emptyErr.includes "no changes"

      sha = await gitExec repoA, [ "rev-parse", "HEAD" ]
      await gitExec repoA, [ "checkout", "--detach", sha ]
      detPlan = Path.join baseDir, "plan-det.yaml"
      await FS.writeFile detPlan, yaml.dump [
        { repo: "repoA", message: "det", files: [ "ok.txt" ]}
      ]
      detErr = await expectReject ->
        executeCommit
          metarepo: metaRoot
          repos: []
          options: { file: detPlan }
      assert detErr.includes "detached"
      await gitExec repoA, [ "checkout", "probe-meta" ]

      await FS.writeFile ( Path.join metaRoot, "root.txt" ), "root\n"
      await gitExec metaRoot, [ "checkout", "-b", "feature" ]
      rootPlan = Path.join baseDir, "plan-root.yaml"
      await FS.writeFile rootPlan, yaml.dump [
        { repo: ".", message: "root", files: [ "root.txt" ]}
      ]
      rootWrong = await expectReject ->
        executeCommit
          metarepo: metaRoot
          repos: []
          options: { file: rootPlan }
      assert rootWrong.includes "expected 'main'"
      await gitExec metaRoot, [ "checkout", "main" ]
      dryRoot = await executeCommit
        metarepo: metaRoot
        repos: []
        options: { file: rootPlan, dryRun: true }
      assert.equal dryRoot.planned[ 0 ].branch, "main"

  test "Presets.load ignores dependencies and honors exclude", ->
    await withTempoLock ->
      await withTempDir "tempo-probe-presets-", ( root ) ->
        nm = Path.join root, "node_modules"
        await FS.mkdir ( Path.join nm, "tempo-prod" ), recursive: true
        await FS.mkdir ( Path.join nm, "tempo-dev" ), recursive: true
        await FS.mkdir ( Path.join root, ".tempo" ), recursive: true
        await FS.writeFile ( Path.join nm, "tempo-prod", "package.json" ),
          JSON.stringify { name: "tempo-prod", main: "index.js" }
        await FS.writeFile ( Path.join nm, "tempo-prod", "index.js" ),
          "exports.default = function(){ throw new Error('PROD'); };\n"
        await FS.writeFile ( Path.join nm, "tempo-dev", "package.json" ),
          JSON.stringify { name: "tempo-dev", main: "index.js" }
        await FS.writeFile ( Path.join nm, "tempo-dev", "index.js" ),
          "exports.default = function(T){ " +
            "T.topic('devt','D',function(){}); };\n"
        manifestBody = JSON.stringify
          name: "meta"
          dependencies: { "tempo-prod": "1.0.0" }
          devDependencies: { "tempo-dev": "1.0.0" }
        await FS.writeFile ( Path.join root, "package.json" ), manifestBody
        await FS.writeFile ( Path.join root, ".tempo", "config.yaml" ),
          yaml.dump { exclude: [ "git", "tempo-dev" ]}

        Tempo.reset()
        loaded = await Presets.load root, Tempo
        assert.deepEqual loaded, []
        assert.deepEqual Tempo.topics(), []

]

export default suite