requiredMethods = [ "resolveUrl", "clone", "pull", "isSafeToPrune" ]

isValidAdapter = ( adapter ) ->
  ( adapter? ) &&
    ( typeof adapter == "object" ) &&
    requiredMethods.every ( method ) -> typeof adapter[ method ] == "function"

Vcs = do ( active = null ) ->

  validate: ( adapter ) ->
    if isValidAdapter adapter
      adapter
    else
      missing = requiredMethods.filter ( method ) ->
        typeof adapter?[ method ] != "function"
      throw new TypeError "Invalid VCS adapter:
        missing #{ missing.join ", " }"

  register: ( adapter, options = {}) ->
    Vcs.validate adapter
    if ( active? ) && !options.override
      throw new Error "VCS adapter is already registered"
    else
      active = adapter
      adapter

  get: -> active

  require: ->
    if active?
      active
    else
      throw new Error "No VCS adapter registered"

  reset: ->
    active = null
    return

  isSafeToPrune: ({ cwd, name }) ->
    if active?
      await active.isSafeToPrune { cwd, name }
    else
      false

export { Vcs }
export default Vcs
