import FS from "node:fs/promises"
import Path from "node:path"
import {
  isDirectory
  isSymlink
  readYAML
  writeYAML
  canonicalizeCwd
} from "./fs"
import { GitIgnore } from "./git-ignore"
import { Repo } from "./repo"
import { Repos } from "./repos"
import { Scripts } from "./scripts"
import { Vcs } from "./vcs"

drain = ( iterator ) ->
  summary = undefined
  loop
    step = await iterator.next()
    if step.done
      summary = step.value
      break
  summary

ensureSymlink = ( target, linkPath ) ->
  existsLink = ( await isSymlink linkPath ) || ( await isDirectory linkPath )
  if !existsLink
    await FS.symlink target, linkPath
  return

normalizeImportEntry = ( entry ) ->
  if typeof entry == "string"
    Repo.parse entry
  else if ( entry?.organization? ) && ( entry?.name? )
    {
      provider: entry.provider ? "github"
      organization: entry.organization
      name: entry.name
      tags: entry.tags
    }
  else
    throw new Error "Invalid import entry: #{ JSON.stringify entry }"

isRepoObjectList = ( repos ) ->
  ( Array.isArray repos ) &&
    ( repos.length > 0 ) &&
    ( typeof repos[ 0 ] == "object" )

resolveTargetRepos = ( options, root ) ->
  if isRepoObjectList options.repos
    options.repos
  else
    await Repos.find { options..., root }

Metarepo =

  Paths:
    root: ".tempo"
    repos: Path.join ".tempo", "repos"
    config: Path.join ".tempo", "config.yaml"
    logs: Path.join ".tempo", "logs"

  resolve: ( name, root = "." ) ->
    if root == "."
      Path.join Metarepo.Paths.repos, name
    else
      Path.join root, Metarepo.Paths.repos, name

  loadConfig: ( root = "." ) ->
    await readYAML ( Path.join root, Metarepo.Paths.config ), {}

  initialize: ( root = "." ) ->
    await FS.mkdir ( Path.join root, Metarepo.Paths.repos ), recursive: true
    await Repos.initialize root
    await Scripts.initialize root
    await GitIgnore.add Metarepo.Paths.repos, root
    await GitIgnore.add Metarepo.Paths.logs, root
    return

  add: ( specifier, options = {}) ->
    root = options.root ? options.cwd ? "."
    await Metarepo.initialize root
    parsed = Repo.parse specifier
    existing = await Repos.get parsed.name, root
    if existing?
      throw new Error "Repository already exists: #{ parsed.name }"
    await Repos.add parsed, root
    try
      await Metarepo.sync options
    catch error
      try
        await Repos.remove parsed, root
      catch
        undefined
      throw error
    parsed

  remove: ( specifier, options = {}) ->
    root = options.root ? options.cwd ? "."
    parsed =
      if specifier.includes "/"
        Repo.parse specifier
      else
        found = await Repos.get specifier, root
        if found?
          found
        else
          throw new Error "Repository not found: #{ specifier }"
    await Repos.remove parsed, root
    repoPath = Metarepo.resolve parsed.name, root
    symlinkPath = Path.join root, parsed.name
    await FS.rm repoPath, recursive: true, force: true
    await FS.rm symlinkPath, force: true
    parsed

  clone: ( specifier, options = {}) ->
    cwd = options.cwd ? "."
    parsed = Repo.parse specifier
    vcs = Vcs.require()
    url = vcs.resolveUrl parsed
    destination = Path.resolve cwd, parsed.name
    await vcs.clone { url, destination, branch: options.branch }
    await Metarepo.sync { options..., root: destination, skipPull: true }
    parsed

  sync: ( options = {}) ->
    root = options.root ? options.cwd ? "."
    await Metarepo.initialize root
    vcs = Vcs.require()
    if !options.skipPull
      await vcs.pull { cwd: root }
    repos = await Repos.load root
    for { provider, organization, name } in repos
      destination = Metarepo.resolve name, root
      if !( await isDirectory destination )
        url = vcs.resolveUrl { provider, organization, name }
        await vcs.clone { url, destination }
      relativeTarget = Path.join Metarepo.Paths.repos, name
      symlinkPath = Path.join root, name
      await ensureSymlink relativeTarget, symlinkPath
    await Metarepo.prune options

  prune: ( options = {}) ->
    root = options.root ? options.cwd ? "."
    reposDirectory = Path.join root, Metarepo.Paths.repos
    pruned = []
    skipped = []
    if await isDirectory reposDirectory
      entries = await FS.readdir reposDirectory, withFileTypes: true
      for entry in entries when entry.isDirectory()
        name = entry.name
        registered = await Repos.get name, root
        if !registered?
          repoPath = Path.join reposDirectory, name
          safe = await Vcs.isSafeToPrune { cwd: repoPath, name }
          if safe
            await FS.rm repoPath, recursive: true, force: true
            symlinkPath = Path.join root, name
            await FS.rm symlinkPath, force: true
            pruned.push name
          else
            options.onWarn? "Unable to prune #{ name }: unsafe or unverified"
            skipped.push name
    { pruned, skipped }

  import: ( filePath, options = {}) ->
    root = options.root ? options.cwd ? "."
    await Metarepo.initialize root
    entries = await readYAML filePath
    if !( Array.isArray entries )
      throw new Error "Expected array in import manifest: #{ filePath }"
    added = []
    for entry in entries
      parsed = normalizeImportEntry entry
      existing = await Repos.get parsed.name, root
      if !existing?
        await Repos.add parsed, root
        added.push parsed
    await Metarepo.sync options
    added

  exec: ( command, args = [], options = {}) ->
    root = options.root ? options.cwd ? "."
    repos = await resolveTargetRepos options, root
    await drain Repos.run { options..., root, repos, command, args }

  run: ( script, args = [], options = {}) ->
    root = options.root ? options.cwd ? "."
    repos = await resolveTargetRepos options, root
    await drain Repos.run { options..., root, repos, script, args }

  tag: ( tags, options = {}) ->
    root = options.root ? options.cwd ? "."
    repos = await Repos.find { options..., root }
    await Repos.tag repos, tags, root
    repos

  untag: ( tags, options = {}) ->
    root = options.root ? options.cwd ? "."
    repos = await Repos.find { options..., root }
    await Repos.untag repos, tags, root
    repos

export { Metarepo }
export default Metarepo
