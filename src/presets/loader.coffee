import FS from "node:fs/promises"
import Module from "node:module"
import Path from "node:path"
import { readYAML } from "../fs"
import { Tempo } from "../tempo"
import GitPreset from "./git"

Name =

  descope: ( qname ) ->
    if qname.startsWith "@"
      ( qname.split "/" )[ 1 ]
    else
      qname

  preset: ( qname ) ->
    if Name.isPreset qname
      ( Name.descope qname )[ 6.. ]
    else
      Name.descope qname

  isPreset: ( qname ) ->
    ( Name.descope qname ).startsWith "tempo-"

isExcluded = ( exclude = [], qname ) ->
  (( Name.preset qname ) in exclude ) ||
    (( Name.descope qname ) in exclude ) ||
    ( qname in exclude )

isValidPreset = ( exclude = [], qname ) ->
  ( Name.isPreset qname ) && !( isExcluded exclude, qname )

readPackageManifest = ( root ) ->
  packagePath = Path.join root, "package.json"
  try
    text = await FS.readFile packagePath, "utf8"
    JSON.parse text
  catch error
    if error.code == "ENOENT"
      {}
    else
      throw error

Presets =

  excluded: isExcluded

  valid: isValidPreset

  resolve: ( options = {}) ->
    { devDependencies = {}, presets = [], exclude = []} = options
    discovered =
      for qname in Object.keys devDependencies when isValidPreset exclude, qname
        qname
    explicit =
      for qname in presets when !( isExcluded exclude, qname )
        qname
    Array.from new Set [ discovered..., explicit... ]

  load: ( root = ".", tempo = Tempo ) ->
    configPath = Path.join root, ".tempo", "config.yaml"
    configuration = await readYAML configPath, {}
    exclude = configuration.exclude ? []
    presets = configuration.presets ? []
    manifest = await readPackageManifest root
    devDependencies = manifest.devDependencies ? {}

    if !( isExcluded exclude, "git" ) && !( isExcluded exclude, "tempo-git" )
      await GitPreset tempo

    resolvedRoot = Path.resolve root
    localNodeModules = Path.join resolvedRoot, "node_modules"
    localRequire = Module.createRequire Path.join resolvedRoot, "package.json"
    qnames = Presets.resolve { devDependencies, presets, exclude }
    for qname in qnames
      resolvedPath =
        localRequire.resolve qname, paths: [ localNodeModules, resolvedRoot ]
      loaded = localRequire resolvedPath
      initializer = loaded?.default ? loaded
      if typeof initializer == "function"
        await initializer tempo
    qnames

export { Name, Presets }
export default Presets
