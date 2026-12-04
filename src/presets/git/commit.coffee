import FS from "node:fs/promises"
import Path from "node:path"
import yaml from "js-yaml"
import {
  isDirectory
  readYAML
  canonicalizeCwd
  execFile
  runFile
} from "../../fs"
import { Repos } from "../../repos"
import { inspectRepo } from "./inspect"

readStdin = ->
  chunks = []
  for await chunk from process.stdin
    chunks.push chunk
  ( Buffer.concat chunks ).toString "utf8"

loadPlan = ( fileOption ) ->
  content =
    if fileOption == "-"
      yaml.load await readStdin()
    else
      await readYAML fileOption
  if Array.isArray content
    content
  else
    throw new Error "Commit plan must be a YAML or JSON array"

defaults =
  maxSymlinkHops: 16

isInsideRoot = ( rootPath, targetPath ) ->
  relative = Path.relative rootPath, targetPath
  ( relative != "" ) &&
    !( relative.startsWith ".." ) &&
    !( Path.isAbsolute relative )

isInsideOrRoot = ( rootPath, targetPath ) ->
  ( targetPath == rootPath ) || ( isInsideRoot rootPath, targetPath )

hasGitSegment = ( filePath ) ->
  segments = ( Path.normalize filePath ).split Path.sep
  ".git" in segments

canonicalizeExistingDir = ( dirPath ) ->
  try
    await FS.realpath dirPath
  catch
    dirPath

isSymlinkConfined = ( realRepoRoot, candidate ) ->
  try
    realTarget = await FS.realpath candidate
    isInsideRoot realRepoRoot, realTarget
  catch
    current = candidate
    confined = true
    hops = 0
    while hops < defaults.maxSymlinkHops
      stats =
        try
          await FS.lstat current
        catch
          null
      if !( stats?.isSymbolicLink() )
        break
      hops += 1
      linkTarget = await FS.readlink current
      resolvedTarget = Path.resolve ( Path.dirname current ), linkTarget
      parentReal = await canonicalizeExistingDir Path.dirname resolvedTarget
      nextPath = Path.join parentReal, Path.basename resolvedTarget
      if !( isInsideRoot realRepoRoot, nextPath )
        confined = false
        break
      current = nextPath
    confined &&
      ( hops < defaults.maxSymlinkHops ) &&
      ( isInsideRoot realRepoRoot, current )

validateFileEntry = ( repoName, realRepoRoot, filePath ) ->
  if ( typeof filePath != "string" ) || ( filePath.trim() == "" )
    "#{ repoName }: file path must be a non-empty string"
  else if filePath.startsWith "-"
    "#{ repoName }: invalid flag-like file path '#{ filePath }'"
  else if hasGitSegment filePath
    "#{ repoName }: cannot stage .git path '#{ filePath }'"
  else
    candidate = Path.resolve realRepoRoot, filePath
    if !( isInsideRoot realRepoRoot, candidate )
      "#{ repoName }: path escapes repository root '#{ filePath }'"
    else
      parentReal = await canonicalizeExistingDir Path.dirname candidate
      if !( isInsideOrRoot realRepoRoot, parentReal )
        "#{ repoName }: symlink escapes repository root '#{ filePath }'"
      else
        relative = Path.relative realRepoRoot, candidate
        onDisk =
          try
            await FS.lstat candidate
            true
          catch
            false
        if onDisk
          if !( await isSymlinkConfined realRepoRoot, candidate )
            "#{ repoName }: symlink escapes repository root '#{ filePath }'"
          else
            null
        else
          tracked =
            await runFile "git",
              [ "ls-files", "--error-unmatch", "--", relative ],
              { cwd: realRepoRoot }
          if tracked.exitCode == 0
            null
          else
            "#{ repoName }: file not found '#{ filePath }'"

checkHasDiff = ({ entry, status, repoPath, normalizedFiles }) ->
  if normalizedFiles?
    result =
      await runFile "git",
        [ "status", "--porcelain=v1", "--", normalizedFiles... ],
        { cwd: repoPath }
    ( result.exitCode == 0 ) && ( result.stdout.trim() != "" )
  else if entry.all
    status.dirty
  else if entry.modified
    ( status.staged > 0 ) || ( status.modified > 0 )
  else
    status.staged > 0

validateRepoFiles = ({ repoName, repoPath, entry }) ->
  errors = []
  normalizedFiles = undefined
  if entry.files?
    if !( Array.isArray entry.files ) || ( entry.files.length == 0 )
      errors.push "#{ repoName }: files must be a non-empty array"
    else
      realRepoRoot = await canonicalizeCwd repoPath
      normalizedFiles = []
      for filePath in entry.files
        fileError = await validateFileEntry repoName, realRepoRoot, filePath
        if fileError?
          errors.push fileError
        else
          candidate = Path.resolve realRepoRoot, filePath
          normalizedFiles.push Path.relative realRepoRoot, candidate
  { errors, normalizedFiles }

validateExistingRepo = ({ entry, repoName, repoPath, isRoot, context }) ->
  { root, cliAllowBranch } = context
  errors = []
  status = await inspectRepo { name: repoName, path: repoPath, root, isRoot }
  if status.error?
    errors.push "#{ repoName }: #{ status.error }"
    { errors }
  else
    allowBranch = ( Boolean cliAllowBranch ) || ( Boolean entry.allowBranch )
    if !allowBranch
      if status.detached
        errors.push "#{ repoName }: HEAD is detached (use --allow-branch)"
      else if status.wrongBranch
        errors.push "#{ repoName }: on branch '#{ status.branch }',
          expected '#{ status.expectedBranch }'"

    if ( entry.files? ) && ( entry.all || entry.modified )
      errors.push "#{ repoName }: cannot combine files with all/modified"
    if entry.all && entry.modified
      errors.push "#{ repoName }: cannot combine --all and --modified"

    fileCheck = await validateRepoFiles { repoName, repoPath, entry }
    errors.push fileCheck.errors...
    normalizedFiles = fileCheck.normalizedFiles

    if errors.length == 0
      hasDiff = await checkHasDiff {
        entry
        status
        repoPath
        normalizedFiles
      }
      if !hasDiff
        errors.push "#{ repoName }: no changes to commit"

    {
      errors
      validated: {
        repo: repoName
        repoPath
        isRoot
        message: entry.message?.trim()
        all: Boolean entry.all
        modified: Boolean entry.modified
        files: normalizedFiles
        branch: status.branch
      }
    }

validateEntry = ( entry, context ) ->
  { root, registeredNames } = context
  errors = []
  repoName = entry.repo
  message = entry.message

  if ( typeof message != "string" ) || ( message.trim() == "" )
    errors.push "#{ repoName ? "<unknown>" }: commit message must be non-empty"

  if ( typeof repoName == "string" ) && ( repoName.trim() != "" )
    isRoot = repoName == "."
    repoPath =
      if isRoot
        root
      else
        Path.join root, ".tempo", "repos", repoName
    if !isRoot && !( registeredNames.has repoName )
      errors.push "#{ repoName }: not registered in .tempo/repos.yaml"
      { errors }
    else if !( await isDirectory repoPath )
      errors.push "#{ repoName }: repository directory does not exist"
      { errors }
    else
      checked = await validateExistingRepo {
        entry
        repoName
        repoPath
        isRoot
        context
      }
      { errors: [ errors..., checked.errors... ], validated: checked.validated }
  else
    errors.push "Commit entry missing repo name"
    { errors }

buildEntriesFromContext = ( context ) ->
  { repos, options } = context
  if options.file?
    if options.message?
      throw new Error "Cannot combine --file with --message"
    await loadPlan options.file
  else if options.message?
    (
      for repo in repos
        {
          repo: repo.name
          message: options.message
          all: Boolean options.all
          modified: Boolean options.modified
          allowBranch: Boolean options.allowBranch
        }
    )
  else
    throw new Error "Must provide --message <msg> or --file <plan>"

executePlanItem = ( item ) ->
  if item.files?
    await execFile "git", [ "add", "--", item.files... ], { cwd: item.repoPath }
  else if item.all
    await execFile "git", [ "add", "-A" ], { cwd: item.repoPath }
  else if item.modified
    await execFile "git", [ "add", "-u" ], { cwd: item.repoPath }

  await execFile "git", [ "commit", "-m", item.message ], { cwd: item.repoPath }
  shaResult =
    await execFile "git", [ "rev-parse", "--short", "HEAD" ],
      { cwd: item.repoPath }
  {
    repo: item.repo
    branch: item.branch
    sha: shaResult.stdout.trim()
    message: item.message
  }

executeCommit = ( context ) ->
  root = context.metarepo ? "."
  entries = await buildEntriesFromContext context
  if entries.length == 0
    throw new Error "No target repositories matched for commit"

  registered = await Repos.load root
  registeredNames = new Set ( registered.map ( repo ) -> repo.name )

  validationContext = {
    root
    registeredNames
    cliAllowBranch: Boolean context.options?.allowBranch
  }

  allErrors = []
  validatedItems = []
  for entry in entries
    result = await validateEntry entry, validationContext
    if result.errors.length > 0
      allErrors.push result.errors...
    else
      validatedItems.push result.validated

  if allErrors.length > 0
    summary = allErrors.join "\n- "
    throw new Error "Pre-flight validation failed:\n- #{ summary }"

  if context.options?.dryRun
    {
      dryRun: true
      planned: validatedItems.map ( item ) ->
        {
          repo: item.repo
          branch: item.branch
          message: item.message
          files: item.files
          all: item.all
          modified: item.modified
        }
      committed: []
      remainingDirty: []
    }
  else
    committed = []
    for item in validatedItems
      committed.push await executePlanItem item

    remainingDirty = []
    for item in validatedItems
      afterStatus = await inspectRepo {
        name: item.repo
        path: item.repoPath
        root
        isRoot: item.isRoot
      }
      if afterStatus.dirty
        remainingDirty.push {
          repo: item.repo
          staged: afterStatus.staged
          modified: afterStatus.modified
          untracked: afterStatus.untracked
          files: afterStatus.files
        }

    {
      dryRun: false
      committed
      remainingDirty
    }

export { executeCommit }
export default executeCommit
