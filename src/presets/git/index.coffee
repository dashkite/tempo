import chalk from "chalk"
import { runFile } from "../../fs"
import { writeStdout } from "../../console"
import { GitVCS } from "./vcs"
import { inspectAll } from "./inspect"
import { registerGitSelectors } from "./selectors"
import { executeCommit } from "./commit"

runGitCommand = ( cwd, args ) ->
  result = await runFile "git", args, { cwd }
  if result.exitCode == 0
    {
      status: "quiescent"
      exitCode: 0
      stdout: result.stdout
      stderr: result.stderr
    }
  else
    {
      status: "failed"
      exitCode: result.exitCode
      stdout: result.stdout
      stderr: result.stderr
      error: result.stderr.trim() || result.stdout.trim() ||
        "git #{ args[ 0 ] } failed with exit #{ result.exitCode }"
    }

runBranchCommand = ( cwd, branch ) ->
  createResult = await runGitCommand cwd, [ "checkout", "-b", branch ]
  if createResult.status == "quiescent"
    pushResult = await runGitCommand cwd, [ "push", "-u", "origin", branch ]
    {
      pushResult...
      stdout: "#{ createResult.stdout }#{ pushResult.stdout }"
      stderr: "#{ createResult.stderr }#{ pushResult.stderr }"
    }
  else
    createResult

runMergeCommand = ( cwd, source, target ) ->
  if target?
    switchResult = await runGitCommand cwd, [ "switch", target ]
    if switchResult.status == "quiescent"
      mergeResult = await runGitCommand cwd, [ "merge", source ]
      {
        mergeResult...
        stdout: "#{ switchResult.stdout }#{ mergeResult.stdout }"
        stderr: "#{ switchResult.stderr }#{ mergeResult.stderr }"
      }
    else
      switchResult
  else
    await runGitCommand cwd, [ "merge", source ]

formatStatusEntry = ( entry ) ->
  branchLabel =
    if entry.detached
      chalk.red "(detached)"
    else if entry.wrongBranch
      chalk.yellow "#{ entry.branch } != #{ entry.expectedBranch }"
    else
      chalk.cyan ( entry.branch ? "(none)" )
  flags = []
  if !entry.exists
    flags.push chalk.red "missing"
  if entry.error?
    flags.push chalk.red entry.error
  if entry.staged > 0
    flags.push chalk.green "staged:#{ entry.staged }"
  if entry.modified > 0
    flags.push chalk.yellow "modified:#{ entry.modified }"
  if entry.untracked > 0
    flags.push chalk.gray "untracked:#{ entry.untracked }"
  if entry.ahead > 0
    flags.push chalk.blue "ahead:#{ entry.ahead }"
  if entry.behind > 0
    flags.push chalk.magenta "behind:#{ entry.behind }"
  summary = if flags.length > 0 then flags.join " " else chalk.green "clean"
  "#{ chalk.bold entry.name } [#{ branchLabel }] #{ summary }"

isNoteworthy = ( entry ) ->
  !entry.exists ||
    ( entry.error? ) ||
    entry.dirty ||
    entry.wrongBranch ||
    ( entry.ahead > 0 ) ||
    ( entry.behind > 0 )

printStatusReport = ( report, options ) ->
  entries =
    if report.root?
      [ report.root, report.repos... ]
    else
      report.repos
  visible =
    if options.all
      entries
    else
      entries.filter isNoteworthy
  if visible.length == 0
    writeStdout chalk.green "All #{ entries.length } repositories clean."
  else
    for entry in visible
      writeStdout formatStatusEntry entry
  if report.missing.length > 0
    writeStdout chalk.red "Missing: #{ report.missing.join ", " }"
  if report.orphaned.length > 0
    writeStdout chalk.yellow "Orphaned: #{ report.orphaned.join ", " }"
  return

printCommitReport = ( report ) ->
  if report.dryRun
    count = report.planned.length
    writeStdout chalk.cyan "Dry run validated #{ count } commit(s):"
    for item in report.planned
      writeStdout "  #{ item.repo } [#{ item.branch }]: #{ item.message }"
  else
    for item in report.committed
      tag = chalk.green "committed"
      info = "#{ item.repo } (#{ item.sha }) [#{ item.branch }]"
      writeStdout "#{ tag } #{ info }: #{ item.message }"
    if report.remainingDirty.length > 0
      names = ( item.repo for item in report.remainingDirty ).join ", "
      writeStdout chalk.yellow "Remaining dirty: #{ names }"
  return

GitPreset = ( Tempo ) ->

  Tempo.vcs GitVCS
  registerGitSelectors Tempo

  Tempo.topic "git", "Git workspace operations", ( topic ) ->

    topic.command "status", "Inspect repository Git status",
      options: [
        [ "--all", "Include clean repositories" ]
        [ "--include-root", "Include the metarepo root repository" ]
      ]
      handler: ( context ) ->
        report = await inspectAll
          repos: context.repos
          root: context.metarepo
          includeRoot: Boolean context.options.includeRoot
        if context.options.json
          writeStdout JSON.stringify report, null, 2
        else
          printStatusReport report, context.options
        report

    topic.command "commit", "Commit changes across repositories",
      options: [
        [ "-A, --all", "Stage all changes including untracked files" ]
        [ "-a, --modified", "Stage all tracked modified files" ]
        [ "-m, --message <msg>", "Commit message" ]
        [ "-f, --file <plan>", "YAML/JSON commit plan file (or - for stdin)" ]
        [ "--dry-run", "Validate commits without mutating Git state" ]
        [ "--allow-branch", "Allow committing on non-aligned branch" ]
      ]
      handler: ( context ) ->
        report = await executeCommit context
        if context.options.json
          writeStdout JSON.stringify report, null, 2
        else
          printCommitReport report
        report

    topic.command "pull", "Pull updates across repositories",
      defaults: { retries: 2 }
      run: ( context ) ->
        await runGitCommand context.cwd, [ "pull" ]

    topic.command "push", "Push commits across repositories",
      defaults: { retries: 1 }
      run: ( context ) ->
        await runGitCommand context.cwd, [ "push" ]

    topic.command "switch <branch>", "Switch branch across repositories",
      defaults: { retries: 0 }
      run: ( context ) ->
        await runGitCommand context.cwd, [ "switch", context.args[ 0 ]]

    topic.command "branch <branch>",
      "Create and push branch across repositories",
      defaults: { retries: 1 }
      run: ( context ) ->
        await runBranchCommand context.cwd, context.args[ 0 ]

    topic.command "merge <source> [target]",
      "Merge branch across repositories",
      defaults: { retries: 0 }
      run: ( context ) ->
        await runMergeCommand context.cwd, context.args[ 0 ], context.args[ 1 ]

    return

  return

export { GitPreset }
export default GitPreset
