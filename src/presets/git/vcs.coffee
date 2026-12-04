import FS from "node:fs/promises"
import Path from "node:path"
import { execFile, runFile } from "../../fs"

GitVCS =

  resolveUrl: ({ provider, organization, name }) ->
    switch provider ? "github"
      when "github"
        "git@github.com:#{ organization }/#{ name }.git"
      when "codeberg"
        "ssh://git@codeberg.org/#{ organization }/#{ name }.git"
      else
        throw new Error "Unsupported VCS provider: #{ provider }"

  clone: ({ url, destination, branch }) ->
    resolvedDestination = Path.resolve destination
    parent = Path.dirname resolvedDestination
    await FS.mkdir parent, recursive: true
    args = [ "clone" ]
    if branch?
      args.push "--branch", branch
    args.push url, resolvedDestination
    await execFile "git", args, { cwd: parent }
    return

  pull: ({ cwd }) ->
    await execFile "git", [ "pull" ], { cwd }
    return

  isSafeToPrune: ({ cwd }) ->
    result =
      await runFile "git", [ "status", "--porcelain=v2", "--branch" ], { cwd }
    if result.exitCode != 0
      false
    else
      rawLines = result.stdout.split "\n"
      lines = rawLines.filter ( line ) -> line != ""
      abLine = lines.find ( line ) -> line.startsWith "# branch.ab "
      ahead =
        if abLine?
          match = /\+(\d+)/.exec abLine
          if match? then Number.parseInt match[ 1 ], 10 else 0
        else
          0
      hasChanges = lines.some ( line ) -> !( line.startsWith "# " )
      ( ahead == 0 ) && !hasChanges

export { GitVCS }
export default GitVCS
