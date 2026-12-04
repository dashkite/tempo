import Crypto from "node:crypto"
import Path from "node:path"
import pLimit from "p-limit"
import { exists, readYAML, writeYAML, runShell } from "./fs"
import { Repo } from "./repo"
import { Selectors } from "./selectors"
import { Scripts, Script } from "./scripts"

defaults =
  batch: 6
  retries: 0
  minMaxPasses: 10

createQueue = ->
  items = []
  waiters = []
  closed = false
  push: ( item ) ->
    if waiters.length > 0
      resolve = waiters.shift()
      resolve { value: item, done: false }
    else
      items.push item
    return
  close: ->
    closed = true
    while waiters.length > 0
      resolve = waiters.shift()
      resolve { value: undefined, done: true }
    return
  next: ->
    if items.length > 0
      Promise.resolve { value: items.shift(), done: false }
    else if closed
      Promise.resolve { value: undefined, done: true }
    else
      new Promise ( resolve ) -> waiters.push resolve

removeItem = ( list, target ) ->
  index = list.indexOf target
  if index >= 0
    list.splice index, 1
  return

nowISO = -> ( new Date() ).toISOString()

fingerprint = ( quiescent, advanced, failed ) ->
  payload = JSON.stringify
    quiescent: ( Array.from quiescent ).sort()
    advanced: ( Array.from advanced ).sort()
    failed: ( Array.from failed ).sort()
  hash = Crypto.createHash "md5"
  hash
    .update payload
    .digest "hex"

normalizeRepos = ( repos = []) ->
  (
    for repo in repos
      if typeof repo == "string"
        { name: repo }
      else
        repo
  )

loadOrder = ( order ) ->
  if Array.isArray order
    order.map ( group ) -> [ group... ]
  else if typeof order == "string"
    loaded = await readYAML order
    if Array.isArray loaded
      loaded.map ( group ) -> [ group... ]
    else
      throw new Error "Expected array of groups in #{ order }"
  else
    undefined

buildPassGroups = ( activeRepos, orderGroups, isFirstPass ) ->
  activeNames = activeRepos.map ( repo ) -> repo.name
  activeSet = new Set activeNames
  if isFirstPass && ( orderGroups? )
    groups = orderGroups.map ( group ) ->
      group.filter ( name ) -> activeSet.has name
    present = new Set()
    for group in groups
      for name in group
        present.add name
    missing = activeNames.filter ( name ) -> !present.has name
    if missing.length > 0
      if groups.length > 0
        groups[ 0 ] = [ missing..., groups[ 0 ]... ]
      else
        groups = [ missing ]
    groups.filter ( group ) -> group.length > 0
  else
    [
      [ activeNames... ].sort()
    ]

runGeneratorTask = ( iterator, callbacks ) ->
  terminal = undefined
  loop
    step = await iterator.next()
    if step.done
      if step.value?
        terminal = step.value
      break
    else
      event = step.value
      switch event?.type
        when "progress"
          callbacks.onProgress event
        when "output"
          callbacks.onOutput ( event.stream ? "stdout" ), ( event.chunk ? "" )
        when "quiescent", "advanced", "failed"
          terminal = event
  if terminal?
    status = terminal.status ? terminal.type ? "quiescent"
    { terminal..., status }
  else
    { status: "quiescent" }

executeTask = ( parameters ) ->
  {
    repo
    cwd
    args
    options
    expandedCommand
    retries
    onOutput
    onProgress
  } = parameters
  startedAt = Date.now()
  try
    outcome =
      if options.task?
        result = options.task { repo, cwd, args, options }
        isGenerator =
          ( result?[ Symbol.asyncIterator ]? ) ||
          ( typeof result?.next == "function" )
        if isGenerator
          await runGeneratorTask result, { onOutput, onProgress }
        else
          resolved = await result
          if ( resolved? ) && ( typeof resolved == "object" )
            status = resolved.status ? resolved.type ? "quiescent"
            { resolved..., status }
          else
            { status: "quiescent" }
      else
        shellResult = await runShell expandedCommand, { cwd, onOutput }
        if shellResult.exitCode == 0
          {
            status: "quiescent"
            exitCode: 0
            stdout: shellResult.stdout
            stderr: shellResult.stderr
          }
        else if shellResult.exitCode == 255
          {
            status: "advanced"
            final: false
            exitCode: 255
            stdout: shellResult.stdout
            stderr: shellResult.stderr
          }
        else
          message =
            shellResult.error?.message ?
              "Command exited with code #{ shellResult.exitCode }"
          {
            status: "failed"
            retryable: retries > 0
            exitCode: shellResult.exitCode
            stdout: shellResult.stdout
            stderr: shellResult.stderr
            error: message
          }
    durationMs = Date.now() - startedAt
    { outcome..., durationMs }
  catch error
    durationMs = Date.now() - startedAt
    {
      status: "failed"
      retryable: retries > 0
      error: error.message ? String error
      durationMs
    }

resolveExecutionOptions = ( options ) ->
  root = options.root ? options.cwd ? "."
  args = options.args ? []
  batch =
    if options.serial
      1
    else
      options.batch ? defaults.batch
  retries = options.retries ? defaults.retries
  determined = Boolean options.determined
  rawCommand = options.command
  mergedOptions =
    if ( rawCommand? ) && ( typeof rawCommand == "object" )
      { options..., ( rawCommand.options ? {})... }
    else
      options
  commandString =
    if typeof rawCommand == "object"
      rawCommand.command
    else
      rawCommand
  expandedCommand =
    if mergedOptions.task?
      undefined
    else if commandString?
      Script.expand commandString, args
    else if mergedOptions.script?
      template = await Scripts.find mergedOptions.script, root
      Script.expand template, args
    else
      throw new Error "Repos.run requires command, script, or task"
  {
    root
    args
    batch
    retries
    determined
    expandedCommand
    commandLabel: commandString
    scriptLabel: mergedOptions.script
    mergedOptions
  }

classifyTermination = ( parameters ) ->
  {
    determined
    passPerturbed
    passFailed
    passFingerprint
    history
    pass
    maxPasses
    remainingActiveCount
  } = parameters
  isQuiescent = ( passFailed.size == 0 ) && !passPerturbed
  if !determined
    { done: true, stagnated: false }
  else if isQuiescent
    { done: true, stagnated: false }
  else if history.has passFingerprint
    { done: true, stagnated: true }
  else if pass >= maxPasses
    { done: true, stagnated: true }
  else if remainingActiveCount == 0
    { done: true, stagnated: false }
  else
    history.add passFingerprint
    { done: false, stagnated: false }

buildSummary = ({ repos, results, passes, stagnated, startedAt }) ->
  quiescent = []
  advanced = []
  failed = []
  for repo in repos
    outcome = results[ repo.name ]
    if outcome?.status == "quiescent"
      quiescent.push repo.name
    else if outcome?.status == "advanced"
      advanced.push repo.name
    else if outcome?.status == "failed"
      failed.push repo.name
  {
    ok: failed.length == 0
    passes
    stagnated
    durationMs: Date.now() - startedAt
    quiescent
    advanced
    failed
    succeeded: quiescent
    results
  }

Repos =

  path: ( root = "." ) ->
    Path.join root, ".tempo", "repos.yaml"

  initialize: ( root = "." ) ->
    path = Repos.path root
    if !( await exists path )
      await writeYAML path, []
    return

  load: ( root = "." ) ->
    repos = await readYAML ( Repos.path root ), []
    repos.map ( repo ) ->
      { repo..., provider: repo.provider ? "github" }

  get: ( name, root = "." ) ->
    repos = await Repos.load root
    repos.find ( repo ) -> repo.name == name

  add: ({ provider, organization, name, tags }, root = "." ) ->
    path = Repos.path root
    repos = await readYAML path, []
    entry = { provider: provider ? "github", organization, name }
    if ( tags? ) && ( tags.length > 0 )
      entry.tags = [ tags... ]
    existing = repos.find ( repo ) -> Repo.same repo, entry
    if existing?
      throw new Error "Repository already registered: #{ name }"
    else
      repos.push entry
      await writeYAML path, repos
    entry

  remove: ({ provider, organization, name }, root = "." ) ->
    path = Repos.path root
    repos = await readYAML path, []
    matchesTarget = ( repo ) ->
      matchesProvider =
        ( !provider? ) || (( repo.provider ? "github" ) == provider )
      ( repo.organization == organization ) &&
        ( repo.name == name ) &&
        matchesProvider
    filtered = repos.filter ( repo ) -> !( matchesTarget repo )
    await writeYAML path, filtered
    return

  tag: ( repos, tags, root = "." ) ->
    for repo in repos
      await Repo.tag repo, tags, root
    return

  untag: ( repos, tags, root = "." ) ->
    for repo in repos
      await Repo.untag repo, tags, root
    return

  find: ( options = {}, context = {}) ->
    root = options.root ? options.cwd ? context.root ? "."
    repos = await Repos.load root
    await Selectors.filter repos, { options..., root }, context

  run: ( options = {}) ->
    startedAt = Date.now()
    repos = normalizeRepos options.repos
    resolved = await resolveExecutionOptions options
    {
      root
      args
      batch
      retries
      determined
      expandedCommand
      commandLabel
      scriptLabel
      mergedOptions
    } = resolved
    maxPasses =
      mergedOptions.maxPasses ?
        ( Math.max defaults.minMaxPasses, repos.length + 2 )
    orderGroups =
      if mergedOptions.order?
        await loadOrder mergedOptions.order
      else
        undefined

    yield {
      type: "run.start"
      timestamp: nowISO()
      command: commandLabel
      script: scriptLabel
      repos: repos.map ( repo ) -> repo.name
      batch
      retries
      determined
    }

    summary = undefined
    if repos.length == 0
      summary = buildSummary {
        repos
        results: {}
        passes: 0
        stagnated: false
        startedAt
      }
      yield {
        type: "run.end"
        timestamp: nowISO()
        passes: 0
        quiescent: []
        advanced: []
        failed: []
        stagnated: false
        durationMs: summary.durationMs
      }
    else
      repoMap = new Map()
      for repo in repos
        repoMap.set repo.name, repo

      settledFinal = new Set()
      history = new Set()
      allResults = {}
      pass = 0
      stagnated = false
      done = false
      limiter = pLimit batch

      while !done
        pass += 1
        activeRepos = repos.filter ( repo ) -> !settledFinal.has repo.name
        if activeRepos.length == 0
          done = true
          break

        groups = buildPassGroups activeRepos, orderGroups, ( pass == 1 )
        failures = {}
        for repo in activeRepos
          failures[ repo.name ] = 0

        passQuiescent = new Set()
        passAdvanced = new Set()
        passFailed = new Set()
        passPerturbed = false

        yield {
          type: "pass.start"
          timestamp: nowISO()
          pass
          groups: groups.map ( group ) -> [ group... ]
        }

        index = 0
        mulligan = true

        while ( index < groups.length ) && ( groups[ index ].length > 0 )
          group = groups[ index ]
          toRun = group.filter ( name ) ->
            !( passQuiescent.has name ) &&
              !( passAdvanced.has name ) &&
              !( passFailed.has name )

          if toRun.length == 0
            mulligan = true
            index += 1
            continue

          queue = createQueue()
          roundOutcomes = []

          pending =
            for repoName in toRun
              do ( repoName ) ->
                limiter ->
                  repoObject = repoMap.get repoName
                  repoCwd =
                    repoObject?.path ?
                      ( Path.join root, ".tempo", "repos", repoName )
                  queue.push {
                    type: "repo.start"
                    timestamp: nowISO()
                    pass
                    repo: repoName
                  }
                  outcome = await executeTask {
                    repo: repoObject
                    cwd: repoCwd
                    args
                    options: mergedOptions
                    expandedCommand
                    retries
                    onOutput: ( stream, chunk ) ->
                      queue.push {
                        type: "repo.output"
                        timestamp: nowISO()
                        pass
                        repo: repoName
                        stream
                        chunk
                      }
                    onProgress: ( progressEvent ) ->
                      queue.push {
                        type: "repo.progress"
                        timestamp: nowISO()
                        pass
                        repo: repoName
                        current: progressEvent.current
                        total: progressEvent.total
                        message: progressEvent.message
                      }
                  }
                  roundOutcomes.push { repoName, outcome }
                  if outcome.status == "quiescent"
                    queue.push {
                      type: "repo.quiescent"
                      timestamp: nowISO()
                      pass
                      repo: repoName
                      exitCode: outcome.exitCode
                      stdout: outcome.stdout
                      stderr: outcome.stderr
                      durationMs: outcome.durationMs
                    }
                  else if outcome.status == "advanced"
                    queue.push {
                      type: "repo.advanced"
                      timestamp: nowISO()
                      pass
                      repo: repoName
                      final: Boolean outcome.final
                      exitCode: outcome.exitCode
                      stdout: outcome.stdout
                      stderr: outcome.stderr
                      durationMs: outcome.durationMs
                    }
                  return

          roundPromise = ( Promise.all pending ).finally -> queue.close()
          loop
            step = await queue.next()
            if step.done
              break
            else
              yield step.value
          await roundPromise

          transientFailures = []
          for { repoName, outcome } in roundOutcomes
            if outcome.status == "quiescent"
              passQuiescent.add repoName
              passFailed.delete repoName
              allResults[ repoName ] = outcome
            else if outcome.status == "advanced"
              passAdvanced.add repoName
              passFailed.delete repoName
              passPerturbed = true
              isFinal = Boolean outcome.final
              if isFinal
                settledFinal.add repoName
              allResults[ repoName ] = { outcome..., final: isFinal }
            else
              isRetryable = ( outcome.retryable != false ) && ( retries > 0 )
              if !isRetryable
                passFailed.add repoName
                allResults[ repoName ] = { outcome..., retryable: false }
                yield {
                  type: "repo.failed"
                  timestamp: nowISO()
                  pass
                  repo: repoName
                  retryable: false
                  exitCode: outcome.exitCode
                  stdout: outcome.stdout
                  stderr: outcome.stderr
                  error: outcome.error ? "Command failed"
                }
              else
                transientFailures.push { repoName, outcome }

          if transientFailures.length > 0
            if mulligan
              mulligan = false
              for { repoName, outcome } in transientFailures
                yield {
                  type: "repo.retry"
                  timestamp: nowISO()
                  pass
                  repo: repoName
                  attempt: failures[ repoName ] + 1
                  maxRetries: retries
                  reason: "mulligan"
                  error: outcome.error
                }
            else
              mulligan = true
              nextIndex = index + 1
              for { repoName, outcome } in transientFailures
                failures[ repoName ] += 1
                if failures[ repoName ] <= retries
                  groups[ nextIndex ] ?= []
                  removeItem group, repoName
                  if !( repoName in groups[ nextIndex ])
                    groups[ nextIndex ].push repoName
                  yield {
                    type: "repo.retry"
                    timestamp: nowISO()
                    pass
                    repo: repoName
                    attempt: failures[ repoName ]
                    maxRetries: retries
                    reason: "demote"
                    error: outcome.error
                  }
                else
                  passFailed.add repoName
                  allResults[ repoName ] = {
                    outcome...
                    retryable: true
                    exhausted: true
                  }
                  yield {
                    type: "repo.failed"
                    timestamp: nowISO()
                    pass
                    repo: repoName
                    retryable: true
                    exhausted: true
                    exitCode: outcome.exitCode
                    stdout: outcome.stdout
                    stderr: outcome.stderr
                    error: outcome.error ? "Retries exhausted"
                  }
              index = nextIndex
          else
            mulligan = true
            index += 1

        passFingerprint = fingerprint passQuiescent, passAdvanced, passFailed
        remainingActiveCount =
          ( repos.filter ( repo ) -> !settledFinal.has repo.name ).length
        termination = classifyTermination {
          determined
          passPerturbed
          passFailed
          passFingerprint
          history
          pass
          maxPasses
          remainingActiveCount
        }
        done = termination.done
        stagnated = termination.stagnated

        yield {
          type: "pass.end"
          timestamp: nowISO()
          pass
          quiescent: ( Array.from passQuiescent ).sort()
          advanced: ( Array.from passAdvanced ).sort()
          failed: ( Array.from passFailed ).sort()
          perturbed: passPerturbed
          stagnated
        }

      summary = buildSummary {
        repos
        results: allResults
        passes: pass
        stagnated
        startedAt
      }
      yield {
        type: "run.end"
        timestamp: nowISO()
        passes: summary.passes
        quiescent: summary.quiescent
        advanced: summary.advanced
        failed: summary.failed
        stagnated: summary.stagnated
        durationMs: summary.durationMs
      }

    return summary

export { Repos }
export default Repos
