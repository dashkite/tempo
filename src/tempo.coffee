import { Vcs } from "./vcs"
import { Selectors } from "./selectors"
import { Repos } from "./repos"

topics = new Map()

createTopicBuilder = ( name, description ) ->
  commands = []
  entry = { name, description, commands }
  topics.set name, entry
  command: ( specifier, commandDescription, options = {}) ->
    hasHandler = typeof options.handler == "function"
    executionOptions =
      if options.executionOptions?
        Boolean options.executionOptions
      else
        !hasHandler
    commands.push {
      specifier
      description: commandDescription
      options: options.options ? []
      defaults: options.defaults ? {}
      executionOptions
      run: options.run ? options.command
      handler: options.handler
    }

Tempo =

  vcs: ( adapter, options = {}) ->
    Vcs.register adapter, options

  # [dust bunny] exemption from parameter-count:
  # Tempo.selector(flagSpec, description, predicate, options?) public contract
  selector: ( flagSpec, description, predicate, options = {}) ->
    Selectors.register { flagSpec, description, predicate, options }

  topic: ( name, description, configure ) ->
    if topics.has name
      throw new Error "Topic '#{ name }' is already claimed"
    else
      builder = createTopicBuilder name, description
      configure builder
      topics.get name

  topics: -> Array.from topics.values()

  execute: ( options = {}) ->
    summary = yield from Repos.run options
    await Promise.resolve()
    return summary

  reset: ->
    Vcs.reset()
    Selectors.reset()
    topics.clear()
    return

export { Tempo }
export default Tempo
