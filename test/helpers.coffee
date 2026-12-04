import FS from "node:fs/promises"
import OS from "node:os"
import Path from "node:path"
import { Tempo } from "../src"

tempoLock = Promise.resolve()

withTempoLock = ( action ) ->
  previous = tempoLock
  release = undefined
  tempoLock = new Promise ( resolve ) -> release = resolve
  await previous
  try
    await action()
  finally
    Tempo.reset()
    release()

withTempDir = ( prefix, action ) ->
  dir = await FS.realpath await FS.mkdtemp Path.join ( OS.tmpdir() ), prefix
  try
    await action dir
  finally
    await FS.rm dir, recursive: true, force: true

export { withTempoLock, withTempDir }
