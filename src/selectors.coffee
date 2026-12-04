import Path from "node:path"
import pLimit from "p-limit"
import { readList, runShell } from "./fs"

defaults =
  concurrency: 8

normalizeRepoName = ( raw ) ->
  trimmed = raw.trim().replace /\/+$/, ""
  if ( trimmed == "" ) || ( trimmed == "." )
    ""
  else
    Path.basename trimmed

parseRepoNames = ( input ) ->
  items =
    if Array.isArray input
      input
    else if typeof input == "string"
      [ input ]
    else
      []
  names = new Set
  for item in items
    if typeof item == "string"
      for part in item.split ","
        normalized = normalizeRepoName part
        if normalized != ""
          names.add normalized
    else if item?.name?
      normalized = normalizeRepoName String item.name
      if normalized != ""
        names.add normalized
  names

splitAndTrim = ( clause ) ->
  clause
    .split "+"
    .map ( term ) -> term.trim()
    .filter ( term ) -> term != ""

parseTagClauses = ( tags ) ->
  if Array.isArray tags
    if tags.length > 0 then [ tags ] else []
  else if typeof tags == "string"
    tags
      .split ","
      .map splitAndTrim
      .filter ( terms ) -> terms.length > 0
  else
    []

camelCase = ( text ) ->
  text.replace /-([a-z])/g, ( _, letter ) -> letter.toUpperCase()

parseFlagName = ( flagSpec ) ->
  tokens = flagSpec.split /[,\s]+/
  longToken = tokens.find ( token ) -> token.startsWith "--"
  if longToken?
    raw = longToken[ 2.. ]
    stripped =
      if raw.startsWith "no-"
        raw[ 3.. ]
      else
        raw
    camelCase stripped
  else
    throw new Error "Selector flagSpec must include a long flag: #{ flagSpec }"

resolveRepoNames = ( input ) ->
  if Array.isArray input
    input
  else if typeof input == "string"
    await readList input
  else
    []

filterWhere = ( repos, command, root ) ->
  limiter = pLimit defaults.concurrency
  checks =
    for repo in repos
      do ( repo ) ->
        limiter ->
          cwd = repo.path ? ( Path.join root, ".tempo", "repos", repo.name )
          result = await runShell command, { cwd }
          { repo, matched: result.exitCode == 0 }
  evaluated = await Promise.all checks
  ( entry.repo for entry in evaluated when entry.matched )

filterWithSelector = ({ repos, selector, value, context }) ->
  limiter = pLimit defaults.concurrency
  checks =
    for repo in repos
      do ( repo ) ->
        limiter ->
          matched = Boolean await selector.predicate repo, value, context
          { repo, matched }
  evaluated = await Promise.all checks
  ( entry.repo for entry in evaluated when entry.matched )

matchesTagClauses = ( clauses ) ->
  ( repo ) ->
    repoTags = repo.tags ? []
    clauses.some ( terms ) ->
      terms.every ( term ) -> term in repoTags

registry = []

Selectors =

  register: ( entry ) ->
    key = parseFlagName entry.flagSpec
    descriptor = {
      key
      flagSpec: entry.flagSpec
      description: entry.description
      predicate: entry.predicate
      options: entry.options ? {}
    }
    existingIndex = registry.findIndex ( item ) -> item.key == key
    if existingIndex >= 0
      registry[ existingIndex ] = descriptor
    else
      registry.push descriptor
    descriptor

  registered: -> [ registry... ]

  reset: ->
    registry.length = 0
    return

  filter: ( repos, options = {}, context = {}) ->
    root = options.root ? options.cwd ? context.root ? "."
    candidates = [ repos... ]

    if options.repos?
      targetNames = parseRepoNames options.repos
      if targetNames.size > 0
        candidates = candidates.filter ( repo ) ->
          targetNames.has repo.name

    if options.tags?
      clauses = parseTagClauses options.tags
      if clauses.length > 0
        candidates = candidates.filter matchesTagClauses clauses

    if options.include?
      included = await resolveRepoNames options.include
      candidates = candidates.filter ( repo ) -> repo.name in included

    if options.exclude?
      excluded = await resolveRepoNames options.exclude
      candidates = candidates.filter ( repo ) -> !( repo.name in excluded )

    if ( options.where? ) && ( candidates.length > 0 )
      candidates = await filterWhere candidates, options.where, root

    selectorContext = {
      root
      metarepoRoot: root
      options
      cache: context.cache ?= {}
      resolve: ( name ) -> Path.join root, ".tempo", "repos", name
    }

    for selector in registry
      value = options[ selector.key ]
      if ( value? ) && ( value != false ) && ( candidates.length > 0 )
        candidates = await filterWithSelector {
          repos: candidates
          selector
          value
          context: selectorContext
        }

    candidates

export { Selectors }
export default Selectors
