import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import ChildProcess from "node:child_process"
import FS from "node:fs/promises"
import Path from "node:path"
import yaml from "js-yaml"
import { Repos, Tempo, GitPreset, Metarepo } from "../src"
import { GitVCS } from "../src/presets/git/vcs"
import { inspectRepo, inspectAll } from "../src/presets/git/inspect"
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

createBareAndClone = ( baseDir, name, branch = "main" ) ->
  bareDir = Path.join baseDir, "remotes", "#{ name }.git"
  seedDir = Path.join baseDir, "seed", name
  await FS.mkdir bareDir, recursive: true
  await gitExec bareDir, [ "init", "--bare", "-b", branch ]
  await initGitRepo seedDir, branch
  await gitExec seedDir, [ "remote", "add", "origin", bareDir ]
  await gitExec seedDir, [ "push", "-u", "origin", branch ]
  { bareDir, seedDir }

setupMetarepo = ( baseDir ) ->
  metaRoot = Path.join baseDir, "demo-meta"
  await initGitRepo metaRoot, "main"
  await FS.writeFile ( Path.join metaRoot, ".gitignore" ),
    ".tempo/repos\nrepo-a\nrepo-b\n"
  await gitExec metaRoot, [ "add", ".gitignore" ]
  await gitExec metaRoot, [ "commit", "-m", "Add gitignore" ]
  reposDir = Path.join metaRoot, ".tempo", "repos"
  await FS.mkdir reposDir, recursive: true

  remoteA = await createBareAndClone baseDir, "repo-a", "demo-meta"
  repoAPath = Path.join reposDir, "repo-a"
  await gitExec baseDir, [
    "clone"
    "--branch"
    "demo-meta"
    remoteA.bareDir
    repoAPath
  ]
  await gitExec repoAPath, [ "config", "user.name", "Tempo Test" ]
  await gitExec repoAPath, [ "config", "user.email", "tempo@dashkite.test" ]
  await FS.symlink ( Path.join ".tempo", "repos", "repo-a" ),
    Path.join metaRoot, "repo-a"

  remoteB = await createBareAndClone baseDir, "repo-b", "other"
  repoBPath = Path.join reposDir, "repo-b"
  await gitExec baseDir, [
    "clone"
    "--branch"
    "other"
    remoteB.bareDir
    repoBPath
  ]
  await gitExec repoBPath, [ "config", "user.name", "Tempo Test" ]
  await gitExec repoBPath, [ "config", "user.email", "tempo@dashkite.test" ]
  await FS.symlink ( Path.join ".tempo", "repos", "repo-b" ),
    Path.join metaRoot, "repo-b"

  await FS.writeFile ( Path.join metaRoot, ".tempo", "repos.yaml" ), yaml.dump [
    { provider: "github", organization: "dashkite", name: "repo-a" }
    { provider: "github", organization: "dashkite", name: "repo-b" }
  ]
  await gitExec metaRoot, [ "add", ".tempo/repos.yaml" ]
  await gitExec metaRoot, [ "commit", "-m", "Add repos.yaml" ]

  { metaRoot, repoAPath, repoBPath, remoteA, remoteB }

expectReject = ( promiseFn ) ->
  failed = false
  message = ""
  try
    await promiseFn()
  catch error
    failed = true
    message = error.message ? String error
  assert.equal failed, true
  message

suite = test "Git Preset", [

  test "GitVCS resolves URLs and checks isSafeToPrune", ->
    assert.equal ( GitVCS.resolveUrl {
      provider: "github"
      organization: "dashkite"
      name: "tempo"
    }), "git@github.com:dashkite/tempo.git"
    assert.equal ( GitVCS.resolveUrl {
      provider: "codeberg"
      organization: "dashkite"
      name: "retry"
    }), "ssh://git@codeberg.org/dashkite/retry.git"

    await withTempDir "tempo-git-prune-", ( baseDir ) ->
      { metaRoot, repoAPath } = await setupMetarepo baseDir

      # Clean synced repo is safe to prune
      assert.equal ( await GitVCS.isSafeToPrune { cwd: repoAPath }), true

      # Untracked file blocks pruning
      untracked = Path.join repoAPath, "scratch.txt"
      await FS.writeFile untracked, "unsaved\n"
      assert.equal ( await GitVCS.isSafeToPrune { cwd: repoAPath }), false
      await FS.rm untracked

      # Unpushed commit (ahead > 0) blocks pruning
      await FS.writeFile ( Path.join repoAPath, "ahead.txt" ), "local\n"
      await gitExec repoAPath, [ "add", "ahead.txt" ]
      await gitExec repoAPath, [ "commit", "-m", "Ahead commit" ]
      assert.equal ( await GitVCS.isSafeToPrune { cwd: repoAPath }), false

      # Non-git directory is fail-safe false
      nonGit = Path.join baseDir, "not-git"
      await FS.mkdir nonGit, recursive: true
      assert.equal ( await GitVCS.isSafeToPrune { cwd: nonGit }), false

  test "inspectAll and git selectors evaluate branch, dirty, ahead, behind", ->
    await withTempoLock ->
      await withTempDir "tempo-git-inspect-", ( baseDir ) ->
        { metaRoot, repoAPath, repoBPath, remoteA } =
          await setupMetarepo baseDir
        Tempo.reset()
        GitPreset Tempo
        # Make repo-a behind upstream by pushing to remoteA from seedDir
        await FS.writeFile ( Path.join remoteA.seedDir, "upstream.txt" ), "up\n"
        await gitExec remoteA.seedDir, [ "add", "upstream.txt" ]
        await gitExec remoteA.seedDir, [ "commit", "-m", "Upstream commit" ]
        await gitExec remoteA.seedDir, [ "push" ]
        await gitExec repoAPath, [ "fetch" ]

        # Make repo-b dirty and ahead
        await FS.writeFile ( Path.join repoBPath, "ahead.txt" ), "local\n"
        await gitExec repoBPath, [ "add", "ahead.txt" ]
        await gitExec repoBPath, [ "commit", "-m", "Local ahead" ]
        await FS.writeFile ( Path.join repoBPath, "dirty.txt" ), "dirty\n"

        # Add an orphan dir
        await FS.mkdir ( Path.join metaRoot, ".tempo/repos/orphan-one" ),
          recursive: true

        report = await inspectAll { root: metaRoot, includeRoot: true }
        assert.equal report.root.name, "."
        assert.equal report.root.expectedBranch, "main"
        assert.equal report.root.wrongBranch, false
        assert.deepEqual report.orphaned, [ "orphan-one" ]

        statusA = report.repos.find ( r ) -> r.name == "repo-a"
        assert.equal statusA.expectedBranch, "demo-meta"
        assert.equal statusA.wrongBranch, false
        assert.equal statusA.behind, 1

        statusB = report.repos.find ( r ) -> r.name == "repo-b"
        assert.equal statusB.branch, "other"
        assert.equal statusB.expectedBranch, "demo-meta"
        assert.equal statusB.wrongBranch, true
        assert.equal statusB.dirty, true
        assert.equal statusB.ahead, 1

        dirtyRepos = await Repos.find { root: metaRoot, dirty: true }
        assert.deepEqual ( dirtyRepos.map ( r ) -> r.name ), [ "repo-b" ]

        behindRepos = await Repos.find { root: metaRoot, behind: true }
        assert.deepEqual ( behindRepos.map ( r ) -> r.name ), [ "repo-a" ]

        aheadRepos = await Repos.find { root: metaRoot, ahead: true }
        assert.deepEqual ( aheadRepos.map ( r ) -> r.name ), [ "repo-b" ]

        wrongRepos = await Repos.find { root: metaRoot, wrongBranch: true }
        assert.deepEqual ( wrongRepos.map ( r ) -> r.name ), [ "repo-b" ]

        byBranch = await Repos.find { root: metaRoot, branch: "demo-meta" }
        assert.deepEqual ( byBranch.map ( r ) -> r.name ), [ "repo-a" ]

  test "commit enforces two-phase pre-flight validation and supports repo .", ->
    await withTempDir "tempo-git-commit-", ( baseDir ) ->
      { metaRoot, repoAPath, repoBPath } = await setupMetarepo baseDir
      await FS.writeFile ( Path.join metaRoot, "root-note.txt" ), "root\n"
      await FS.writeFile ( Path.join repoAPath, "keep.txt" ), "keep\n"
      await FS.writeFile ( Path.join repoAPath, "extra.txt" ), "unstaged\n"
      await FS.writeFile ( Path.join repoBPath, "b.txt" ), "b\n"

      beforeHeadA = await gitExec repoAPath, [ "rev-parse", "HEAD" ]

      # Pre-flight fails on wrong branch in repo-b: repo-a MUST NOT commit
      wrongBranchPlan = Path.join baseDir, "bad-branch-plan.yaml"
      await FS.writeFile wrongBranchPlan, yaml.dump [
        { repo: "repo-a", message: "Commit A", files: [ "keep.txt" ]}
        { repo: "repo-b", message: "Commit B", all: true }
      ]
      branchErr = await expectReject ->
        executeCommit { metarepo: metaRoot, repos: [], options: {
          file: wrongBranchPlan
        }}
      assert branchErr.includes "Pre-flight validation failed"
      assert.equal ( await gitExec repoAPath, [ "rev-parse", "HEAD" ]),
        beforeHeadA

      # Pre-flight blocks path escape, .git, and flag-like paths
      unsafePlan = Path.join baseDir, "unsafe-plan.yaml"
      await FS.writeFile unsafePlan, yaml.dump [
        { repo: "repo-a", message: "Bad1", files: [ "../escape.txt" ]}
        { repo: "repo-a", message: "Bad2", files: [ ".git/config" ]}
        { repo: "repo-a", message: "Bad3", files: [ "-f" ]}
      ]
      unsafeErr = await expectReject ->
        executeCommit { metarepo: metaRoot, repos: [], options: {
          file: unsafePlan
        }}
      assert unsafeErr.includes "escapes repository root"
      assert unsafeErr.includes "cannot stage .git"
      assert unsafeErr.includes "flag-like"

      # Dry run validates without mutating
      goodPlan = Path.join baseDir, "good-plan.yaml"
      await FS.writeFile goodPlan, yaml.dump [
        { repo: ".", message: "Root commit", files: [ "root-note.txt" ]}
        { repo: "repo-a", message: "Subrepo commit", files: [ "keep.txt" ]}
      ]
      dryResult = await executeCommit {
        metarepo: metaRoot
        repos: []
        options: { file: goodPlan, dryRun: true }
      }
      assert.equal dryResult.dryRun, true
      assert.equal dryResult.planned.length, 2
      assert.equal ( await gitExec repoAPath, [ "rev-parse", "HEAD" ]),
        beforeHeadA

      # Real plan execution commits both root "." and repo-a, reports extra.txt
      commitResult = await executeCommit {
        metarepo: metaRoot
        repos: []
        options: { file: goodPlan }
      }
      assert.equal commitResult.dryRun, false
      assert.equal commitResult.committed.length, 2
      assert.equal commitResult.committed[ 0 ].repo, "."
      assert.equal commitResult.committed[ 0 ].branch, "main"
      assert.equal commitResult.committed[ 1 ].repo, "repo-a"
      assert.equal commitResult.committed[ 1 ].branch, "demo-meta"
      assert.equal commitResult.remainingDirty.length, 1
      assert.equal commitResult.remainingDirty[ 0 ].repo, "repo-a"

      # CLI sweep mode with --allow-branch commits repo-b
      sweepCli = await cliExec metaRoot, [
        "git"
        "commit"
        "--json"
        "-R"
        "repo-b"
        "-A"
        "-m"
        "Sweep B"
        "--allow-branch"
      ]
      assert.equal sweepCli.exitCode, 0
      sweepReport = JSON.parse sweepCli.stdout
      assert.equal sweepReport.committed.length, 1
      assert.equal sweepReport.committed[ 0 ].repo, "repo-b"

  test "tempo git switch, push, and pull operate via runner", ->
    await withTempDir "tempo-git-runner-", ( baseDir ) ->
      { metaRoot, repoAPath, repoBPath } = await setupMetarepo baseDir

      # Switch repo-b onto demo-meta branch via CLI
      await gitExec repoBPath, [ "branch", "demo-meta" ]
      switchRes = await cliExec metaRoot, [
        "git"
        "switch"
        "--json"
        "-R"
        "repo-b"
        "demo-meta"
      ]
      assert.equal switchRes.exitCode, 0
      parsedSwitch = JSON.parse switchRes.stdout
      assert.equal parsedSwitch.ok, true
      assert.equal ( await gitExec repoBPath, [ "branch", "--show-current" ]),
        "demo-meta"

      # Commit and push repo-a via runner
      await FS.writeFile ( Path.join repoAPath, "pushed.txt" ), "hi\n"
      await gitExec repoAPath, [ "add", "pushed.txt" ]
      await gitExec repoAPath, [ "commit", "-m", "Push me" ]
      pushRes = await cliExec metaRoot, [
        "git"
        "push"
        "--json"
        "-R"
        "repo-a"
      ]
      assert.equal pushRes.exitCode, 0
      assert.equal ( JSON.parse pushRes.stdout ).ok, true

  test "clones relative destinations without duplicating .tempo/repos", ->
    await withTempoLock ->
      await withTempDir "tempo-rel-clone-", ( baseDir ) ->
        remote = await createBareAndClone baseDir, "rel-pkg", "main"
        metaRoot = Path.join baseDir, "rel-meta"
        await initGitRepo metaRoot, "main"
        await gitExec metaRoot, [ "remote", "add", "origin", remote.bareDir ]
        await FS.mkdir ( Path.join metaRoot, ".tempo", "repos" ),
          recursive: true
        await FS.writeFile ( Path.join metaRoot, ".tempo", "repos.yaml" ),
          yaml.dump [
            { provider: "github", organization: "dashkite", name: "rel-pkg" }
          ]

        GitPreset Tempo
        localVcs = {
          GitVCS...
          resolveUrl: -> remote.bareDir
          pull: ->
        }
        Tempo.vcs localVcs, { override: true }

        originalCwd = process.cwd()
        try
          process.chdir metaRoot
          await GitVCS.clone {
            url: remote.bareDir
            destination: ".tempo/repos/direct-clone"
          }
          directPath = Path.join metaRoot, ".tempo", "repos", "direct-clone"
          nestedPath = Path.join metaRoot, ".tempo", "repos", ".tempo"
          directStat = await FS.stat directPath
          assert.equal directStat.isDirectory(), true
          nestedExists =
            try
              await FS.access nestedPath
              true
            catch
              false
          assert.equal nestedExists, false

          await FS.rm directPath, recursive: true, force: true
          await Metarepo.sync { root: "." }
          syncedPath = Path.join metaRoot, ".tempo", "repos", "rel-pkg"
          syncedStat = await FS.stat syncedPath
          assert.equal syncedStat.isDirectory(), true
          nestedAfterSync =
            try
              await FS.access nestedPath
              true
            catch
              false
          assert.equal nestedAfterSync, false
        finally
          process.chdir originalCwd

  test "inspectRepo distinguishes missing dirs from broken non-git dirs", ->
    await withTempDir "tempo-inspect-exists-", ( baseDir ) ->
      metaRoot = Path.join baseDir, "inspect-meta"
      await FS.mkdir ( Path.join metaRoot, ".tempo", "repos" ),
        recursive: true
      brokenDir = Path.join metaRoot, ".tempo", "repos", "broken-repo"
      await FS.mkdir brokenDir, recursive: true
      await FS.writeFile ( Path.join metaRoot, ".tempo", "repos.yaml" ),
        yaml.dump [
          { organization: "dashkite", name: "missing-repo" }
          { organization: "dashkite", name: "broken-repo" }
        ]

      missingResult = await inspectRepo
        name: "missing-repo"
        path: Path.join metaRoot, ".tempo", "repos", "missing-repo"
        root: metaRoot
        isRoot: false
      assert.equal missingResult.exists, false

      brokenResult = await inspectRepo
        name: "broken-repo"
        path: brokenDir
        root: metaRoot
        isRoot: false
      assert.equal brokenResult.exists, true
      assert.equal ( brokenResult.error? ), true

      report = await inspectAll { root: metaRoot }
      assert.deepEqual report.missing, [ "missing-repo" ]

]

export default suite
