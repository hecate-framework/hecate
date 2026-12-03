-- A filter that tags every log record of a request with the id of the
-- request, so that the records of one request can be found together.
local log = require("hecate.log")

local request_context = {}

--- A filter. The id is the value of the header field `X-Request-Id` when the
--- client sent one, else a number that counts the requests of this process.
---@return hecate.kernel.Filter
function request_context.filter()
  local count = 0
  return {
    handle = function(_, request, next)
      count = count + 1
      local id = request.fields:get("X-Request-Id") or ("r-" .. count)
      -- Everything logged while `next` runs, by this request and by the
      -- computations it starts, carries `request_id`.
      return log.bind({ request_id = id }, next, request)
    end,
  }
end

return request_context
