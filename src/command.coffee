import Path from "node:path"
import chalk from "chalk"
import { InvalidArgumentError } from "commander"
import { Repos } from "./repos"
import { Selectors } from "./selectors"
import { Tempo } from "./tempo"
import { Console, writeStdout, writeStderr } from "./console"

parsePositiveInt = ( value ) ->
  parsed = Number.parseInt value, 10
  if ( Number.isInteger parsed ) && ( parsed >= 1 )
    parsed
  else
    throw new InvalidArgumentError "Expected positive integer, got '#{ value }'"

parseNonNegativeInt = ( value ) ->
  parsed = Number.parseInt value, 10
  if ( Number.isInteger parsed ) && ( parsed >= 0 )
    parsed
  else
    throw new InvalidArgumentError "Expected integer >= 0, got '#{ value }'"

normalizeRepoToken = ( token ) ->
  trimmed = token.trim().replace /\/+$/, ""
  if ( trimmed == "" ) || ( trimmed == "." )
    ""
  else
    Path.basename trimmed

collectRepos = ( value, previous = []) ->
  items = if Array.isArray value then value else [ value ]
  parts = []
  for item in items when typeof item == "string"
    for part in item.split ","
      normalized = normalizeRepoToken part
      if normalized != ""
        parts.push normalized
  [ previous..., parts... ]

quoteShellArg = ( argument ) ->
  if /[\s"'\\$`]/.test argument
    JSON.stringify argument
  else
    argument

buildExecCommand = ( command, args ) ->
  if !( /\$(?:\d|@)/.test command ) && ( args.length > 0 )
    quoted = ( quoteShellArg argument for argument in args )
    "#{ command } #{ quoted.join " " }"
  else
    command

resolveRetries = ( options, commandDefaults = {}) ->
  if options.retries?
    options.retries
  else if ( commandDefaults.retries? ) && ( commandDefaults.retries != 0 )
    commandDefaults.retries
  else if options.determined
    6
  else
    commandDefaults.retries ? 0

reportError = ( error, options = {}) ->
  process.exitCode = 1
  if options.json
    payload =
      ok: false
      error: error.message ? String error
    writeStdout JSON.stringify payload, null, 2
  else
    writeStderr chalk.red "tempo: #{ error.message ? error }"
  return

buildTopicExecutionOptions = ( parameters ) ->
  { root, repos, args, options, commandSpecifier } = parameters
  defaults = commandSpecifier.defaults ? {}
  retries = resolveRetries options, defaults
  batch =
    if options.serial
      1
    else
      options.batch ? defaults.batch ? 6
  executionOptions = {
    options...
    root
    repos
    args
    retries
    batch
    determined: Boolean ( options.determined ? defaults.determined )
  }
  if typeof commandSpecifier.run == "function"
    executionOptions.task = commandSpecifier.run
  else
    executionOptions.command = commandSpecifier.run
  executionOptions

Command =

  addSelectorOptions: ( command ) ->
    command
      .option "-R, --repos <repos...>",
        "Repository names (supports shell expansion)",
        collectRepos
      .option "-t, --tags <expr>",
        "Tag expression (, for OR, + for AND)"
      .option "-i, --include <file>",
        "YAML or JSON file of repositories to include"
      .option "-x, --exclude <file>",
        "YAML or JSON file of repositories to exclude"
      .option "-w, --where <command>",
        "Shell predicate command (keep exit code 0)"

    for selector in Selectors.registered()
      command.option selector.flagSpec, selector.description
    command

  addOutputOptions: ( command ) ->
    command
      .option "--json", "Emit deterministic JSON output"
      .option "-v, --verbose", "Show output for all repositories"

  addExecutionOptions: ( command, defaults = {}) ->
    command
      .option "-s, --serial", "Run command serially (batch size 1)"
      .option "-b, --batch <n>",
        "Run command for <n> repositories in parallel",
        parsePositiveInt,
        defaults.batch ? 6
      .option "-r, --retries <n>",
        "Allow <n> retries per repository",
        parseNonNegativeInt
      .option "-d, --determined",
        "Repeat passes until quiescence or stagnation",
        Boolean defaults.determined
      .option "-o, --order <file>",
        "Partial ordering YAML or JSON file"
      .option "--log",
        "Write JSON event log to .tempo/logs/"
      .option "-l, --logfile <file>",
        "Write JSON event log to <file>"
      .option "-P, --no-progress",
        "Disable TTY progress indicator"

  wrapWorkspace: ( handler ) ->
    ( args..., options, _command ) ->
      try
        result = await handler.apply null, [ args..., options ]
        if ( options.json ) && ( result? )
          writeStdout JSON.stringify result, null, 2
      catch error
        reportError error, options
      return

  wrapExec: ->
    ( rawArgs... ) ->
      [ command, args, options ] = rawArgs
      try
        root = process.cwd()
        repos = await Repos.find { options..., root }
        resolvedCommand = buildExecCommand command, args
        retries = resolveRetries options
        iterator = Tempo.execute {
          options...
          root
          repos
          command: resolvedCommand
          args
          retries
        }
        await Console.consume iterator, { options..., root }
      catch error
        reportError error, options
      return

  wrapRun: ->
    ( rawArgs... ) ->
      [ script, args, options ] = rawArgs
      try
        root = process.cwd()
        repos = await Repos.find { options..., root }
        retries = resolveRetries options
        iterator = Tempo.execute {
          options...
          root
          repos
          script
          args
          retries
        }
        await Console.consume iterator, { options..., root }
      catch error
        reportError error, options
      return

  wrapTopicHandler: ( commandSpecifier ) ->
    ( args..., options, _command ) ->
      try
        root = process.cwd()
        repos = await Repos.find { options..., root }
        await commandSpecifier.handler {
          metarepo: root
          repos
          options
          args
        }
      catch error
        reportError error, options
      return

  wrapTopicExecution: ( commandSpecifier ) ->
    ( args..., options, _command ) ->
      try
        root = process.cwd()
        repos = await Repos.find { options..., root }
        executionOptions = buildTopicExecutionOptions {
          root
          repos
          args
          options
          commandSpecifier
        }
        iterator = Tempo.execute executionOptions
        await Console.consume iterator, { options..., root }
      catch error
        reportError error, options
      return

export { Command }
export default Command
