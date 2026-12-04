import Path from "node:path"
import { readYAML, writeYAML } from "./fs"

reposPath = ( root = "." ) ->
  Path.join root, ".tempo", "repos.yaml"

invalidSpecifier = ( specifier ) ->
  new Error "Invalid repository specifier: #{ specifier }"

normalizeTags = ( tags = []) ->
  items =
    if Array.isArray tags
      tags
    else if typeof tags == "string"
      [ tags ]
    else
      []
  normalized = []
  for item in items
    if typeof item == "string"
      for part in item.split ","
        trimmed = part.trim()
        if trimmed != ""
          normalized.push trimmed
  normalized

Repo =

  parse: ( specifier ) ->
    if ( typeof specifier == "string" ) && ( specifier.trim() != "" )
      trimmed = specifier.trim()
      if trimmed.includes ":"
        parts = trimmed.split ":"
        if ( parts.length != 2 ) || !parts[ 0 ] || !parts[ 1 ]
          throw invalidSpecifier specifier
        [ provider, path ] = parts
      else
        provider = "github"
        path = trimmed
      segments = path.split "/"
      if ( segments.length != 2 ) || !segments[ 0 ] || !segments[ 1 ]
        throw invalidSpecifier specifier
      {
        provider
        organization: segments[ 0 ]
        name: segments[ 1 ]
      }
    else
      throw invalidSpecifier specifier

  same: ( first, second ) ->
    (( first.provider ? "github" ) == ( second.provider ? "github" )) &&
      ( first.organization == second.organization ) &&
      ( first.name == second.name )

  save: ( repo, root = "." ) ->
    path = reposPath root
    repos = await readYAML path, []
    updated =
      for entry in repos
        if Repo.same entry, repo
          repo
        else
          entry
    await writeYAML path, updated

  tag: ( repo, tags, root = "." ) ->
    existing = repo.tags ? []
    added = normalizeTags tags
    repo.tags = Array.from new Set [ existing..., added... ]
    await Repo.save repo, root

  untag: ( repo, tags, root = "." ) ->
    existing = repo.tags ? []
    removed = normalizeTags tags
    repo.tags = existing.filter ( tag ) -> !( tag in removed )
    await Repo.save repo, root

export { Repo }
export default Repo
