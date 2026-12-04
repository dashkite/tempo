import Path from "node:path"
import { exists, readYAML, writeYAML } from "./fs"

Scripts =

  path: ( root = "." ) ->
    Path.join root, ".tempo", "scripts.yaml"

  initialize: ( root = "." ) ->
    path = Scripts.path root
    if !( await exists path )
      await writeYAML path, {}
    return

  load: ( root = "." ) ->
    await readYAML ( Scripts.path root ), {}

  find: ( name, root = "." ) ->
    scripts = await Scripts.load root
    if scripts[ name ]?
      scripts[ name ]
    else
      throw new Error "Script not found: #{ name }"

Script =

  expand: ( text, args = []) ->
    text
      .replaceAll /\$(\d)/g, ( _, index ) ->
        if args[ index ]?
          args[ index ]
        else
          throw new Error "Missing positional argument $#{ index }"
      .replaceAll /\$@/g, -> args.join " "

export { Scripts, Script }
export default Scripts
