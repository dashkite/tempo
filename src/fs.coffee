import ChildProcess from "node:child_process"
import FS from "node:fs/promises"
import Path from "node:path"
import yaml from "js-yaml"

exists = ( path ) ->
  try
    await FS.access path
    true
  catch
    false

isDirectory = ( path ) ->
  try
    ( await FS.stat path ).isDirectory()
  catch
    false

isSymlink = ( path ) ->
  try
    ( await FS.lstat path ).isSymbolicLink()
  catch
    false

readText = ( path, fallback ) ->
  try
    await FS.readFile path, "utf8"
  catch error
    if ( error.code == "ENOENT" ) && ( fallback? )
      fallback
    else
      throw error

writeText = ( path, content ) ->
  await FS.mkdir ( Path.dirname path ), recursive: true
  await FS.writeFile path, content, "utf8"

readYAML = ( path, fallback ) ->
  try
    text = await FS.readFile path, "utf8"
    ( yaml.load text ) ? fallback
  catch error
    if ( error.code == "ENOENT" ) && ( fallback? )
      fallback
    else
      throw error

writeYAML = ( path, data ) ->
  await FS.mkdir ( Path.dirname path ), recursive: true
  await FS.writeFile path, ( yaml.dump data ), "utf8"

normalizeListEntry = ( entry ) ->
  if typeof entry == "string"
    entry
  else if entry?.name?
    entry.name
  else
    throw new Error "Invalid repository list entry: #{ JSON.stringify entry }"

readList = ( path ) ->
  data = await readYAML path
  if Array.isArray data
    data.map normalizeListEntry
  else
    throw new Error "Expected array in #{ path }"

canonicalizeCwd = ( directory = "." ) ->
  resolved = Path.resolve directory
  try
    await FS.realpath resolved
  catch
    resolved

spawnEnvironment = ( directory = ".", extraEnv = {}) ->
  cwd = await canonicalizeCwd directory
  env = Object.assign {}, process.env, extraEnv, PWD: cwd
  { cwd, env }

runFile = ( command, args = [], options = {}) ->
  { cwd, env } = await spawnEnvironment ( options.cwd ? "." ), options.env
  new Promise ( resolve ) ->
    ChildProcess.execFile command, args, {
      cwd
      env
      shell: false
      maxBuffer: options.maxBuffer ? ( 10 * 1024 * 1024 )
    }, ( error, stdout, stderr ) ->
      if error?
        code = if typeof error.code == "number" then error.code else 1
        resolve {
          exitCode: code
          stdout: stdout ? ""
          stderr: stderr ? ""
          error
        }
      else
        resolve { exitCode: 0, stdout: stdout ? "", stderr: stderr ? "" }

execFile = ( command, args = [], options = {}) ->
  result = await runFile command, args, options
  if result.exitCode == 0
    result
  else
    fallbackMessage = "#{ command } exited with code #{ result.exitCode }"
    message = result.stderr.trim() || result.stdout.trim() ||
      result.error?.message || fallbackMessage
    failure = new Error message
    failure.exitCode = result.exitCode
    failure.stdout = result.stdout
    failure.stderr = result.stderr
    throw failure

runShell = ( command, options = {}) ->
  { cwd, env } = await spawnEnvironment ( options.cwd ? "." ), options.env
  new Promise ( resolve ) ->
    stdoutChunks = []
    stderrChunks = []
    settled = false
    child = ChildProcess.spawn command, [], {
      cwd
      env
      shell: true
      stdio: [ "ignore", "pipe", "pipe" ]
    }
    child.stdout.on "data", ( chunk ) ->
      text = chunk.toString "utf8"
      stdoutChunks.push text
      options.onOutput? "stdout", text
    child.stderr.on "data", ( chunk ) ->
      text = chunk.toString "utf8"
      stderrChunks.push text
      options.onOutput? "stderr", text
    child.on "error", ( error ) ->
      if !settled
        settled = true
        resolve {
          exitCode: 1
          stdout: stdoutChunks.join ""
          stderr: stderrChunks.join ""
          error
        }
    child.on "close", ( code ) ->
      if !settled
        settled = true
        resolve {
          exitCode: code ? 1
          stdout: stdoutChunks.join ""
          stderr: stderrChunks.join ""
        }

export {
  exists
  isDirectory
  isSymlink
  readText
  writeText
  readYAML
  writeYAML
  readList
  canonicalizeCwd
  spawnEnvironment
  runFile
  execFile
  runShell
}
