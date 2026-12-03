-- Errors are classes too: one hierarchy, a stable code, a context and a cause.
-- Run it from the project directory: `hecate run tour/classes_errors.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")

local cause = core.StateError("the shelf is closed", { context = { shelf = "poetry" } })
local failure = core.IoError("could not save the shelf", { cause = cause })

print(core.is_instance_of(cause, core.PreconditionError), failure.code)
-- Prints: true	hecate.core.IoError
print(cause.context.shelf, failure.cause == cause)
-- Prints: poetry	true

-- The cause chain, as `tostring` renders it.
print(tostring(failure))
-- Prints: hecate.core.IoError: could not save the shelf
-- caused by: hecate.core.StateError: the shelf is closed
