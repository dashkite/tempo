import Path from "node:path"
import { readText, writeText } from "./fs"

GitIgnore =

  path: ( root = "." ) ->
    Path.join root, ".gitignore"

  load: ( root = "." ) ->
    text = await readText ( GitIgnore.path root ), ""
    text
      .split "\n"
      .filter ( line ) -> line != ""

  save: ( lines, root = "." ) ->
    content =
      if lines.length > 0
        "#{ lines.join "\n" }\n"
      else
        ""
    await writeText ( GitIgnore.path root ), content

  add: ( entry, root = "." ) ->
    lines = await GitIgnore.load root
    if !( entry in lines )
      lines.push entry
      await GitIgnore.save lines, root
    return

  remove: ( entry, root = "." ) ->
    lines = await GitIgnore.load root
    filtered = lines.filter ( line ) -> line != entry
    if filtered.length != lines.length
      await GitIgnore.save filtered, root
    return

export { GitIgnore }
export default GitIgnore
