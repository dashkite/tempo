import Path from "node:path"
import { inspectRepo } from "./inspect"

getStatus = ( repo, context ) ->
  context.cache.gitInspect ?= new Map()
  cache = context.cache.gitInspect
  if !( cache.has repo.name )
    root = context.metarepoRoot ? "."
    repoPath = repo.path ? ( Path.join root, ".tempo", "repos", repo.name )
    cache.set repo.name, inspectRepo {
      name: repo.name
      path: repoPath
      root
      isRoot: false
    }
  await cache.get repo.name

registerGitSelectors = ( Tempo ) ->

  Tempo.selector "--dirty",
    "Select repositories with uncommitted changes",
    ( repo, _, context ) ->
      ( await getStatus repo, context ).dirty

  Tempo.selector "--ahead",
    "Select repositories ahead of upstream",
    ( repo, _, context ) ->
      ( await getStatus repo, context ).ahead > 0

  Tempo.selector "--behind",
    "Select repositories behind upstream",
    ( repo, _, context ) ->
      ( await getStatus repo, context ).behind > 0

  Tempo.selector "-B, --branch <name>",
    "Select repositories currently on <name>",
    ( repo, branchName, context ) ->
      ( await getStatus repo, context ).branch == branchName

  Tempo.selector "--wrong-branch",
    "Select repositories not on expected branch",
    ( repo, _, context ) ->
      ( await getStatus repo, context ).wrongBranch

  return

export { registerGitSelectors }
export default registerGitSelectors
