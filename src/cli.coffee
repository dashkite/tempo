import FS from "node:fs/promises"
import Path from "node:path"
import { program } from "commander"
import { Metarepo } from "./metarepo"
import { Tempo } from "./tempo"
import { Presets } from "./presets/loader"
import { Command } from "./command"

readPackageVersion = ->
  try
    path = Path.resolve __dirname, "../../../package.json"
    pkg = JSON.parse await FS.readFile path, "utf8"
    pkg.version ? "0.11.0"
  catch
    "0.11.0"

registerWorkspaceCommands = ->
  addCmd = program
    .command "add"
    .description "Add a repository to the metarepo"
    .alias "a"
    .argument "<repo>", "Repository specifier (org/name or provider:org/name)"
  Command.addOutputOptions addCmd
  addCmd
    .option "-P, --no-progress", "Disable TTY progress indicator"
    .action Command.wrapWorkspace ( repo, _options ) ->
      await Metarepo.add repo

  removeCmd = program
    .command "remove"
    .description "Remove a repository from the metarepo"
    .aliases [ "rm", "del", "delete" ]
    .argument "<repo>", "Repository specifier or name"
  Command.addOutputOptions removeCmd
  removeCmd
    .option "-P, --no-progress", "Disable TTY progress indicator"
    .action Command.wrapWorkspace ( repo, _options ) ->
      await Metarepo.remove repo

  cloneCmd = program
    .command "clone"
    .description "Clone a metarepo and its constituent repositories"
    .argument "<metarepo>", "Metarepo specifier (org/name or provider:org/name)"
    .option "-b, --branch <branch>", "Branch name to check out"
  Command.addOutputOptions cloneCmd
  cloneCmd
    .option "-P, --no-progress", "Disable TTY progress indicator"
    .action Command.wrapWorkspace ( metarepo, options ) ->
      await Metarepo.clone metarepo, options

  syncCmd = program
    .command "sync"
    .description "Synchronize local workspace with .tempo/repos.yaml"
  Command.addOutputOptions syncCmd
  syncCmd
    .option "-P, --no-progress", "Disable TTY progress indicator"
    .action Command.wrapWorkspace ->
      await Metarepo.sync()

  importCmd = program
    .command "import"
    .description "Import repositories from a YAML manifest"
    .argument "<path>", "Path to YAML manifest file"
  Command.addOutputOptions importCmd
  importCmd
    .option "-P, --no-progress", "Disable TTY progress indicator"
    .action Command.wrapWorkspace ( filePath ) ->
      await Metarepo.import filePath

  tagCmd = program
    .command "tag"
    .description "Add tags to selected repositories"
  Command.addSelectorOptions tagCmd
  Command.addOutputOptions tagCmd
  tagCmd
    .argument "<tags...>", "Tags to apply"
    .action Command.wrapWorkspace ( tags, options ) ->
      await Metarepo.tag tags, options

  untagCmd = program
    .command "untag"
    .description "Remove tags from selected repositories"
  Command.addSelectorOptions untagCmd
  Command.addOutputOptions untagCmd
  untagCmd
    .argument "<tags...>", "Tags to remove"
    .action Command.wrapWorkspace ( tags, options ) ->
      await Metarepo.untag tags, options
  return

registerExecutionCommands = ->
  execCmd = program
    .command "exec"
    .description "Run a command across repositories"
    .passThroughOptions()
  Command.addSelectorOptions execCmd
  Command.addExecutionOptions execCmd
  Command.addOutputOptions execCmd
  execCmd
    .argument "<command>", "Command to execute"
    .argument "[arguments...]", "Arguments to pass, if any"
    .action Command.wrapExec()

  runCmd = program
    .command "run"
    .description "Run a saved script from .tempo/scripts.yaml"
  Command.addSelectorOptions runCmd
  Command.addExecutionOptions runCmd
  Command.addOutputOptions runCmd
  runCmd
    .argument "<script>", "Script name"
    .argument "[arguments...]", "Positional arguments to expand"
    .action Command.wrapRun()
  return

registerTopicCommands = ->
  for topic in Tempo.topics()
    topicCmd = program
      .command topic.name
      .description topic.description
    for commandSpecifier in topic.commands
      sub = topicCmd
        .command commandSpecifier.specifier
        .description commandSpecifier.description
      Command.addSelectorOptions sub
      if commandSpecifier.executionOptions
        Command.addExecutionOptions sub, commandSpecifier.defaults
      Command.addOutputOptions sub
      for optionTuple in commandSpecifier.options
        sub.option optionTuple...
      if commandSpecifier.handler?
        sub.action Command.wrapTopicHandler commandSpecifier
      else
        sub.action Command.wrapTopicExecution commandSpecifier
  return

main = ->
  version = await readPackageVersion()
  program
    .name "tempo"
    .version version
    .enablePositionalOptions()

  await Presets.load process.cwd(), Tempo

  registerWorkspaceCommands()
  registerExecutionCommands()
  registerTopicCommands()

  await program.parseAsync process.argv
  return

do ->
  try
    await main()
  catch error
    console.error "tempo: #{ error.message ? error }"
    process.exitCode = 1
