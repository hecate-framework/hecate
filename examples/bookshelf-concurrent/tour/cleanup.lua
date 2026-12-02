-- What the cleanup of a cancelled computation may do. Run it from the project
-- directory: `hecate run tour/cleanup.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local archive = {}

  -- A cleanup that has to wait: it saves the progress of the import to a
  -- slow service.
  local function save_progress()
    reactor.sleep(0.01)
    archive[#archive + 1] = "progress saved"
  end

  --- An import that is too slow for its deadline, and whose `<close>`
  --- variable runs `cleanup` as the import is cancelled.
  local function import_with(cleanup)
    archive = {}
    local ok, err = pcall(reactor.deadline, 0.02, function()
      local _ <close> = setmetatable({}, { __close = cleanup })
      reactor.sleep(1) -- the import
    end)
    return ok, core.name(err), #archive
  end

  -- Unprotected: the scope is cancelled, so the wait of the cleanup raises
  -- again and the progress is lost.
  print(import_with(save_progress))
  -- Prints: false	DeadlineExceededError	0

  -- In a shield, bounded by a deadline of its own, the cleanup completes.
  -- The error of the deadline is raised all the same.
  print(import_with(function() reactor.shield(1, save_progress) end))
  -- Prints: false	DeadlineExceededError	1
end)
