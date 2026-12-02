-- The importer: fetches the records of many ISBNs with a few workers.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local records = require("shelfwork.records")

local importer = {}

--- Fetches the record of each ISBN, `workers` at a time. A producer sends the
--- ISBNs through a channel with room for two, so it waits when the workers
--- are busy; each worker takes the next ISBN when it is free.
---@async
---@param isbns string[]
---@param workers integer
---@param on_done? fun(record: shelfwork.Record)  called as each record is ready
---@return shelfwork.Record[] records  in the order of `isbns`
function importer.run(isbns, workers, on_done)
  local jobs = reactor.Channel(2)
  local result = {}
  reactor.scope(function(scope)
    scope:fork(function()
      for index, isbn in ipairs(isbns) do jobs:send({ index = index, isbn = isbn }) end
      jobs:close()
    end)
    for _ = 1, workers do
      scope:fork(function()
        while true do
          local ok, job = pcall(jobs.receive, jobs)
          if not ok then
            -- Closed and drained: the work is over. Anything else is a failure.
            if core.is_instance_of(job, core.ClosedChannelError) then return end
            error(job, 0)
          end
          result[job.index] = records.fetch(job.isbn)
          if on_done then on_done(result[job.index]) end
        end
      end)
    end
  end)
  return result
end

return importer
