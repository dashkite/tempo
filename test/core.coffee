import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import ChildProcess from "node:child_process"
import FS from "node:fs/promises"
import Path from "node:path"
import yaml from "js-yaml"
import {
  Metarepo
  Repo
  Repos
  Tempo
  Vcs
  Presets
} from "../src"
import { Console } from "../src/console"
import { withTempoLock, withTempDir } from "./helpers"

tempoRoot = Path.resolve __dirname, "../..", ".."
tempoBin = Path.join tempoRoot, "bin", "tempo"

execCli = ( cwd, args ) ->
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

exists = ( path ) ->
  try
    await FS.access path
    true
  catch
    false

makeMockVcs = ( unsafeNames = new Set() ) ->
  cloned = []
  pulled = []
  prunedChecks = []
  adapter =
    resolveUrl: ({ provider, organization, name }) ->
      "mock://#{ provider }/#{ organization }/#{ name }.git"
    clone: ({ url, destination, branch }) ->
      cloned.push { url, destination, branch }
      await FS.mkdir destination, recursive: true
      await FS.writeFile ( Path.join destination, "README.md" ), "# #{ url }\n"
    pull: ({ cwd }) ->
      pulled.push cwd
      return
    isSafeToPrune: ({ cwd, name }) ->
      prunedChecks.push { cwd, name }
      !( unsafeNames.has name )
  { adapter, cloned, pulled, prunedChecks }

suite = test "Core", [

  test "Repo.parse handles shorthand, explicit provider, and errors", ->
    shorthand = Repo.parse "dashkite/tempo"
    assert.deepEqual shorthand, {
      provider: "github"
      organization: "dashkite"
      name: "tempo"
    }
    explicit = Repo.parse "codeberg:dashkite/retry"
    assert.deepEqual explicit, {
      provider: "codeberg"
      organization: "dashkite"
      name: "retry"
    }
    for bad in [ "", "tempo", "github:", ":dashkite/tempo", "a/b/c", "a:b:c/d" ]
      threw = false
      try
        Repo.parse bad
      catch
        threw = true
      assert.equal threw, true
    return

  test "lazy initialization avoids mutating workspace on queries/exec", ->
    await withTempDir "tempo-lazy-", ( root ) ->
      reposDir = Path.join root, ".tempo", "repos"
      await FS.mkdir ( Path.join reposDir, "alpha" ), recursive: true
      reposFile = Path.join root, ".tempo", "repos.yaml"
      await FS.writeFile reposFile, yaml.dump [
        { provider: "github", organization: "dashkite", name: "alpha" }
      ]

      summary = await Metarepo.exec "echo hello", [], { root }
      assert.equal summary.ok, true
      assert.deepEqual summary.quiescent, [ "alpha" ]
      assert.equal ( await exists ( Path.join root, ".gitignore" )), false
      assert.equal ( await exists ( Path.join root, ".tempo/logs" )), false
      assert.equal ( await exists ( Path.join root, ".tempo/scripts.yaml" )),
        false

  test "add, import, sync, prune, and remove with mock VCS", ->
    await withTempoLock ->
      await withTempDir "tempo-lifecycle-", ( root ) ->
        Tempo.reset()
        unsafe = new Set [ "orphan-unsafe" ]
        mock = makeMockVcs unsafe
        Tempo.vcs mock.adapter

        await Metarepo.add "dashkite/alpha", { root }
        assert.equal ( await exists ( Path.join root, ".tempo/repos/alpha" )),
          true
        assert.equal ( await exists ( Path.join root, "alpha" )), true
        gitignore = await FS.readFile ( Path.join root, ".gitignore" ), "utf8"
        assert gitignore.includes ".tempo/repos"
        assert gitignore.includes ".tempo/logs"

        manifestPath = Path.join root, "import.yaml"
        await FS.writeFile manifestPath, yaml.dump [
          "codeberg:dashkite/beta"
          { organization: "dashkite", name: "gamma", tags: [ "core" ]}
        ]
        await Metarepo.import manifestPath, { root }
        loaded = await Repos.load root
        assert.equal loaded.length, 3
        beta = await Repos.get "beta", root
        assert.equal beta.provider, "codeberg"
        gamma = await Repos.get "gamma", root
        assert.deepEqual gamma.tags, [ "core" ]

        # Create safe and unsafe orphans inside .tempo/repos
        safeOrphan = Path.join root, ".tempo/repos/orphan-safe"
        unsafeOrphan = Path.join root, ".tempo/repos/orphan-unsafe"
        await FS.mkdir safeOrphan, recursive: true
        await FS.mkdir unsafeOrphan, recursive: true
        await FS.symlink ".tempo/repos/orphan-safe",
          Path.join root, "orphan-safe"
        await FS.writeFile ( Path.join root, ".tempo/note.txt" ), "keep"

        warnings = []
        pruneResult = await Metarepo.prune
          root: root
          onWarn: ( message ) -> warnings.push message
        assert.deepEqual pruneResult.pruned, [ "orphan-safe" ]
        assert.deepEqual pruneResult.skipped, [ "orphan-unsafe" ]
        assert.equal ( await exists safeOrphan ), false
        assert.equal ( await exists ( Path.join root, "orphan-safe" )), false
        assert.equal ( await exists unsafeOrphan ), true
        assert.equal ( await exists ( Path.join root, ".tempo/note.txt" )), true
        assert.equal warnings.length, 1

        # Fail-safe prune when no VCS adapter is registered
        Vcs.reset()
        prunable = await Vcs.isSafeToPrune { cwd: unsafeOrphan, name: "x" }
        assert.equal prunable, false

        await Metarepo.remove "alpha", { root }
        assert.equal ( await exists ( Path.join root, ".tempo/repos/alpha" )),
          false
        assert.equal ( await exists ( Path.join root, "alpha" )), false

  test "selectors filter by repo names, tags, include/exclude, and presets", ->
    await withTempoLock ->
      await withTempDir "tempo-selectors-", ( root ) ->
        Tempo.reset()
        Tempo.selector "--has-marker", "Has marker file", ( repo, _, ctx ) ->
          await exists Path.join ( ctx.resolve repo.name ), "marker.txt"

        for name in [ "genie-a", "genie-b", "amen" ]
          dir = Path.join root, ".tempo", "repos", name
          await FS.mkdir dir, recursive: true
          if name != "genie-b"
            await FS.writeFile ( Path.join dir, "marker.txt" ), "ok\n"

        await FS.writeFile ( Path.join root, ".tempo", "repos.yaml" ),
          yaml.dump [
            { organization: "dashkite", name: "genie-a", tags: [ "core", "js" ]}
            { organization: "dashkite", name: "genie-b", tags: [ "core" ]}
            { organization: "dashkite", name: "amen", tags: [ "test", "js" ]}
          ]

        includeFile = Path.join root, "include.yaml"
        excludeFile = Path.join root, "exclude.yaml"
        await FS.writeFile includeFile, yaml.dump [ "genie-a", { name: "amen" }]
        await FS.writeFile excludeFile, yaml.dump [ "amen" ]

        byNames = await Repos.find
          root: root
          repos: [ "genie-a/", "./genie-b/", "notes.md" ]
        assert.deepEqual ( byNames.map ( r ) -> r.name ),
          [ "genie-a", "genie-b" ]

        literalWildcard = await Repos.find { root, repos: [ "genie-*" ]}
        assert.deepEqual literalWildcard, []

        byTags = await Repos.find { root, tags: "core+js,test" }
        assert.deepEqual ( byTags.map ( r ) -> r.name ), [ "genie-a", "amen" ]

        byWhere = await Repos.find { root, where: "test -f marker.txt" }
        assert.deepEqual ( byWhere.map ( r ) -> r.name ), [ "genie-a", "amen" ]

        byIntersection = await Repos.find
          root: root
          tags: "js"
          include: includeFile
          exclude: excludeFile
          hasMarker: true
        assert.deepEqual ( byIntersection.map ( r ) -> r.name ), [ "genie-a" ]

  test "Tempo host protocol validates VCS, topics, and devDependencies", ->
    await withTempoLock ->
      await withTempDir "tempo-presets-", ( root ) ->
        Tempo.reset()
        invalidThrew = false
        try
          Tempo.vcs { resolveUrl: -> "" }
        catch error
          invalidThrew = error instanceof TypeError
        assert.equal invalidThrew, true

        mock1 = ( makeMockVcs() ).adapter
        mock2 = ( makeMockVcs() ).adapter
        Tempo.vcs mock1
        dupThrew = false
        try
          Tempo.vcs mock2
        catch
          dupThrew = true
        assert.equal dupThrew, true
        Tempo.vcs mock2, { override: true }
        assert.equal Vcs.get(), mock2

        Tempo.topic "demo", "Demo topic", ( topic ) ->
          topic.command "ping", "Ping", { handler: -> "pong" }
        topicDup = false
        try
          Tempo.topic "demo", "Dup", ->
        catch
          topicDup = true
        assert.equal topicDup, true

        resolved = Presets.resolve
          devDependencies:
            "@dashkite/tempo-pnpm": "^0.1.0"
            "tempo-custom": "^1.0.0"
            "lodash": "^4.0.0"
          dependencies:
            "tempo-ignored-prod": "^1.0.0"
          presets: [ "local-explicit" ]
          exclude: [ "custom" ]
        assert.deepEqual resolved, [
          "@dashkite/tempo-pnpm"
          "local-explicit"
        ]

        # Test Presets.load loading an external tempo-* preset from node_modules
        Tempo.reset()
        presetDir = Path.join root, "node_modules", "@dashkite", "tempo-demo"
        await FS.mkdir presetDir, recursive: true
        await FS.writeFile ( Path.join presetDir, "package.json" ),
          JSON.stringify { name: "@dashkite/tempo-demo", main: "index.js" }
        await FS.writeFile ( Path.join presetDir, "index.js" ),
          "exports.default = function(Tempo) { " +
            "Tempo.topic('demo2', 'Demo', function(t) { " +
            "t.command('hi', 'Hi', { handler: function() {} }); }); };\n"
        packageManifest = JSON.stringify
          name: "sample-metarepo"
          devDependencies:
            "@dashkite/tempo-demo": "1.0.0"
          dependencies:
            "tempo-should-not-load": "1.0.0"
        await FS.writeFile ( Path.join root, "package.json" ), packageManifest
        await FS.mkdir ( Path.join root, ".tempo" ), recursive: true
        await FS.writeFile ( Path.join root, ".tempo", "config.yaml" ),
          yaml.dump { exclude: [ "git" ]}

        loaded = await Presets.load root, Tempo
        assert.deepEqual loaded, [ "@dashkite/tempo-demo" ]
        assert.equal Vcs.get(), null
        assert.deepEqual ( Tempo.topics().map ( t ) -> t.name ), [ "demo2" ]

  test "canonicalizes cwd and PWD for child processes across symlinks", ->
    await withTempDir "tempo-pwd-", ( root ) ->
      realRepo = Path.join root, ".tempo", "repos", "alpha"
      await FS.mkdir realRepo, recursive: true
      linkRepo = Path.join root, "alpha"
      await FS.symlink ( Path.join ".tempo", "repos", "alpha" ), linkRepo
      symlinkParent = Path.join root, "workspace-link"
      await FS.symlink root, symlinkParent

      summary = await Metarepo.exec "pwd -L", [],
        root: symlinkParent
        repos: [{ name: "alpha", path: Path.join symlinkParent, "alpha" }]
      assert.equal summary.ok, true
      assert.equal summary.results.alpha.stdout.trim(), realRepo

      summary2 = await Metarepo.exec "pwd -L", [],
        root: symlinkParent
        repos: [{ name: "alpha" }]
      assert.equal summary2.ok, true
      assert.equal summary2.results.alpha.stdout.trim(), realRepo

  test "Console.consume keeps logs opt-in and handles CLI flags", ->
    await withTempDir "tempo-cli-", ( root ) ->
      repoDir = Path.join root, ".tempo", "repos", "amen"
      await FS.mkdir repoDir, recursive: true
      await FS.writeFile ( Path.join root, ".tempo", "repos.yaml" ), yaml.dump [
        { organization: "dashkite", name: "amen", tags: [ "test" ]}
      ]

      # Variadic -R uses -- or an intervening option before <command> in exec
      execResult = await execCli root, [
        "exec"
        "--json"
        "-R"
        "amen/"
        "--"
        "echo"
        "hello-cli"
      ]
      assert.equal execResult.exitCode, 0
      parsed = JSON.parse execResult.stdout
      assert.equal parsed.ok, true
      assert.deepEqual parsed.summary.quiescent, [ "amen" ]
      assert.equal parsed.results.amen.stdout.trim(), "hello-cli"
      assert.equal ( await exists ( Path.join root, ".tempo", "logs" )), false

      # Opt-in --logfile writes event log (and terminates variadic -R)
      logPath = Path.join root, "custom-events.json"
      logResult = await execCli root, [
        "exec"
        "-R"
        "amen"
        "--json"
        "-l"
        logPath
        "echo"
        "logged"
      ]
      assert.equal logResult.exitCode, 0
      events = JSON.parse await FS.readFile logPath, "utf8"
      assert Array.isArray events
      assert events.some ( event ) -> event.type == "run.end"

      # tempo tag <tags...> -R <repo> works cleanly
      tagResult = await execCli root, [ "tag", "core", "module", "-R", "amen" ]
      assert.equal tagResult.exitCode, 0
      amen = await Repos.get "amen", root
      assert.deepEqual amen.tags, [ "test", "core", "module" ]

      # Invalid integer for --batch fails cleanly
      badBatch = await execCli root, [ "exec", "--batch", "abc", "echo", "x" ]
      assert.equal ( badBatch.exitCode != 0 ), true

      # Handler-backed git status omits executionOptions
      statusHelp = await execCli root, [ "git", "status", "--help" ]
      assert.equal statusHelp.exitCode, 0
      assert !( statusHelp.stdout.includes "--batch" )
      assert statusHelp.stdout.includes "--json"

      pullHelp = await execCli root, [ "git", "pull", "--help" ]
      assert.equal pullHelp.exitCode, 0
      assert pullHelp.stdout.includes "--batch"
      assert pullHelp.stdout.includes "--retries"

      # Also test Console.consume directly without mutating runner exitCode
      savedExitCode = process.exitCode
      try
        consumed = await Console.consume ( Repos.run {
          root
          repos: [{ name: "amen" }]
          task: -> { status: "quiescent" }
        }), { json: false, progress: false }
        assert.equal consumed.ok, true
      finally
        process.exitCode = savedExitCode

]

export default suite
