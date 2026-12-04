import Path from "node:path"
import chalk from "chalk"
import { writeText } from "./fs"

writeStdout = ( text = "" ) ->
  process.stdout.write "#{ text }\n"
  return

writeStderr = ( text = "" ) ->
  process.stderr.write "#{ text }\n"
  return

makeLogPath = ( options = {}) ->
  if options.logfile?
    options.logfile
  else if options.log
    root = options.root ? options.cwd ? "."
    timestamp = ( new Date() ).toISOString()
    Path.join root, ".tempo", "logs", "#{ timestamp }.json"
  else
    undefined

renderProgress = ( state, active ) ->
  if active
    total = state.total
    done = state.completed
    line = "[ tempo ] pass #{ state.pass }: #{ done }/#{ total }"
    process.stdout.write "\r#{ line }\x1b[K"
  return

clearProgress = ( active ) ->
  if active
    process.stdout.write "\r\x1b[K"
  return

printRepoHeader = ( event ) ->
  tag = chalk.magenta "[ #{ event.repo } ]"
  if event.type == "repo.quiescent"
    writeStdout "#{ tag } #{ chalk.green "ok" }"
  else if event.type == "repo.advanced"
    writeStdout "#{ tag } #{ chalk.yellow "advanced" }"
  else
    codeLabel =
      if event.exitCode?
        " (exit #{ event.exitCode })"
      else
        ""
    writeStderr "#{ tag } #{ chalk.red "failed#{ codeLabel }" }"
    if ( event.error? ) && (( event.stderr ? "" ).trim() == "" )
      writeStderr chalk.red event.error
  return

printRepoOutput = ( event, options ) ->
  stdout = event.stdout ? ""
  stderr = event.stderr ? ""
  hasOutput = ( stdout.trim() != "" ) || ( stderr.trim() != "" )
  if options.verbose || hasOutput || ( event.type == "repo.failed" )
    printRepoHeader event
    if stdout.trim() != ""
      process.stdout.write stdout
      if !( stdout.endsWith "\n" )
        process.stdout.write "\n"
    if stderr.trim() != ""
      process.stderr.write stderr
      if !( stderr.endsWith "\n" )
        process.stderr.write "\n"
  return

printRunSummary = ( event ) ->
  parts = [
    chalk.green "quiescent: #{ event.quiescent.length }"
  ]
  if event.advanced.length > 0
    parts.push chalk.yellow "advanced: #{ event.advanced.length }"
  if event.failed.length > 0
    parts.push chalk.red "failed: #{ event.failed.length }"
  if event.stagnated
    parts.push chalk.yellow "stagnated"
  seconds = ( event.durationMs / 1000 ).toFixed 2
  summaryText = "#{ parts.join ", " } (#{ seconds }s)"
  writeStdout "#{ chalk.magenta "[ tempo ]" } #{ summaryText }"
  return

formatJSON = ( summary ) ->
  JSON.stringify {
    ok: summary.ok
    passes: summary.passes
    stagnated: summary.stagnated
    durationMs: summary.durationMs
    results: summary.results
    summary: {
      quiescent: summary.quiescent
      advanced: summary.advanced
      failed: summary.failed
    }
  }, null, 2

Console =

  writeStdout: writeStdout

  writeStderr: writeStderr

  consume: ( iterator, options = {}) ->
    events = []
    progressActive =
      ( Boolean process.stdout.isTTY ) &&
        ( options.progress != false ) &&
        !options.json
    progressState = { total: 0, completed: 0, pass: 1 }

    summary = undefined
    loop
      step = await iterator.next()
      if step.done
        summary = step.value
        break
      else
        event = step.value
        events.push event
        if !options.json
          switch event.type
            when "run.start"
              progressState.total = event.repos.length
            when "pass.start"
              progressState.pass = event.pass
              progressState.completed = 0
              renderProgress progressState, progressActive
            when "repo.quiescent", "repo.advanced", "repo.failed"
              progressState.completed += 1
              clearProgress progressActive
              printRepoOutput event, options
              renderProgress progressState, progressActive
            when "pass.end"
              clearProgress progressActive
            when "run.end"
              clearProgress progressActive
              printRunSummary event

    logPath = makeLogPath options
    if logPath?
      await writeText logPath, JSON.stringify events, null, 2

    if summary?.failed?.length > 0
      process.exitCode = 1

    if ( options.json ) && ( summary? )
      writeStdout formatJSON summary

    summary

export { Console, formatJSON, writeStdout, writeStderr }
export default Console
