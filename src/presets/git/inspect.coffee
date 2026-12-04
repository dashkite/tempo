import FS from "node:fs/promises"
import Path from "node:path"
import pLimit from "p-limit"
import {
  isDirectory
  readYAML
  canonicalizeCwd
  runFile
} from "../../fs"
import { Repos } from "../../repos"

defaults =
  concurrency: 8
  rootBranch: "main"

parseAheadBehind = ( line ) ->
  match = /\+(\d+)\s+-(\d+)/.exec line
  if match?
    {
      ahead: Number.parseInt match[ 1 ], 10
      behind: Number.parseInt match[ 2 ], 10
    }
  else
    { ahead: 0, behind: 0 }

parsePorcelainV2 = ( stdout ) ->
  branch = null
  detached = false
  upstream = null
  ahead = 0
  behind = 0
  staged = []
  modified = []
  untracked = []

  lines = stdout
    .split "\n"
    .filter ( line ) -> line != ""

  for line in lines
    if line.startsWith "# branch.head "
      head = line[ 14.. ]
      if head == "(detached)"
        detached = true
        branch = null
      else
        branch = head
    else if line.startsWith "# branch.upstream "
      upstream = line[ 18.. ]
    else if line.startsWith "# branch.ab "
      counts = parseAheadBehind line
      ahead = counts.ahead
      behind = counts.behind
    else if line.startsWith "? "
      untracked.push line[ 2.. ]
    else if line.startsWith "1 "
      match = /^1 (.)(.) \S+ \S+ \S+ \S+ \S+ \S+ (.+)$/.exec line
      if match?
        if match[ 1 ] != "."
          staged.push match[ 3 ]
        if match[ 2 ] != "."
          modified.push match[ 3 ]
    else if line.startsWith "2 "
      match = /^2 (.)(.) \S+ \S+ \S+ \S+ \S+ \S+ \S+ ([^\t]+)/.exec line
      if match?
        if match[ 1 ] != "."
          staged.push match[ 3 ]
        if match[ 2 ] != "."
          modified.push match[ 3 ]
    else if line.startsWith "u "
      match = /^u (.)(.) \S+ \S+ \S+ \S+ \S+ \S+ \S+ \S+ (.+)$/.exec line
      if match?
        staged.push match[ 3 ]
        modified.push match[ 3 ]

  {
    branch
    detached
    upstream
    ahead
    behind
    staged: staged.length
    modified: modified.length
    untracked: untracked.length
    dirty:
      ( staged.length > 0 ) ||
      ( modified.length > 0 ) ||
      ( untracked.length > 0 )
    files: { staged, modified, untracked }
  }

resolveExpectedBranch = ( root, isRoot ) ->
  if isRoot
    options = await readYAML ( Path.join root, ".tempo", "config.yaml" ), {}
    options.rootBranch ? defaults.rootBranch
  else
    realRoot = await canonicalizeCwd root
    Path.basename realRoot

buildMissingInspection = ({ name, path, expectedBranch, exists, error }) ->
  {
    name
    path
    exists: Boolean exists
    error
    branch: null
    detached: false
    expectedBranch
    wrongBranch: false
    upstream: null
    ahead: 0
    behind: 0
    staged: 0
    modified: 0
    untracked: 0
    dirty: false
    files: { staged: [], modified: [], untracked: []}
  }

inspectRepo = ( parameters ) ->
  { name, path, root, isRoot } = parameters
  expectedBranch = await resolveExpectedBranch root, Boolean isRoot
  dirExists = await isDirectory path
  if !dirExists
    buildMissingInspection { name, path, expectedBranch, exists: false }
  else
    result =
      await runFile "git", [ "status", "--porcelain=v2", "--branch" ],
        { cwd: path }
    if result.exitCode != 0
      buildMissingInspection {
        name
        path
        expectedBranch
        exists: true
        error: result.stderr.trim() || "Not a git repository"
      }
    else
      parsed = parsePorcelainV2 result.stdout
      wrongBranch = parsed.detached || ( parsed.branch != expectedBranch )
      {
        name
        path
        exists: true
        expectedBranch
        wrongBranch
        parsed...
      }

findOrphans = ( root, registeredRepos ) ->
  reposDir = Path.join root, ".tempo", "repos"
  registeredNames = new Set ( registeredRepos.map ( repo ) -> repo.name )
  if await isDirectory reposDir
    entries = await FS.readdir reposDir, withFileTypes: true
    orphans = []
    for entry in entries
      if entry.isDirectory() && !( registeredNames.has entry.name )
        orphans.push entry.name
    orphans
  else
    []

inspectAll = ( parameters = {}) ->
  { repos, root = ".", includeRoot = false } = parameters
  limiter = pLimit defaults.concurrency
  registered = await Repos.load root
  targetRepos = repos ? registered
  inspections =
    await Promise.all do ->
      (
        for repo in targetRepos
          do ( repo ) ->
            limiter ->
              repoPath =
                repo.path ? ( Path.join root, ".tempo", "repos", repo.name )
              inspectRepo {
                name: repo.name
                path: repoPath
                root
                isRoot: false
              }
      )
  rootStatus =
    if includeRoot
      await inspectRepo { name: ".", path: root, root, isRoot: true }
    else
      undefined
  missing =
    ( entry.name for entry in inspections when !entry.exists )
  orphaned = await findOrphans root, registered
  {
    repos: inspections
    root: rootStatus
    missing
    orphaned
  }

export { inspectRepo, inspectAll, parsePorcelainV2, resolveExpectedBranch }
